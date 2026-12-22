import Foundation

/// The parts of a stream that were already listened to, so going back over them costs nothing and a gap is found.
public struct ListenedStretches: Sendable, Equatable {
    /// Two stretches closer than this are one: a segment's sound is a little longer or shorter than its playlist says.
    private static let seam = 0.75

    public private(set) var stretches: [ClosedRange<Double>] = []

    public init() {}

    public mutating func add(from: Double, to: Double) {
        guard to > from else { return }
        var low = from, high = to
        stretches.removeAll { stretch in
            guard stretch.lowerBound <= high + Self.seam, stretch.upperBound >= low - Self.seam else { return false }
            low = min(low, stretch.lowerBound)
            high = max(high, stretch.upperBound)
            return true
        }
        let place = stretches.firstIndex { $0.lowerBound > low } ?? stretches.count
        stretches.insert(low ... high, at: place)
    }

    /// How far what was said is known without a hole from `time` on: `time` itself when it was not listened to.
    public func knownUntil(from time: Double) -> Double {
        stretches.first { $0.lowerBound <= time + Self.seam && $0.upperBound >= time }?.upperBound ?? time
    }

    public mutating func removeAll() {
        stretches = []
    }
}
