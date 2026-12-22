import Foundation

/// The parts of a stream that were already listened to, so going back over them costs nothing and a gap is found.
public struct ListenedStretches: Sendable, Equatable {
    /// Two stretches closer than this are one: a segment's sound is a little longer or shorter than its playlist says.
    public static let seam = 0.75

    public private(set) var stretches: [ClosedRange<Double>] = []
    /// Where the live stream had nothing to listen to, as during an ad. Its recording may have what was said there.
    public private(set) var holes: [ClosedRange<Double>] = []

    public init() {}

    public mutating func add(from: Double, to: Double) {
        Self.add(from: from, to: to, to: &stretches)
    }

    public mutating func addHole(from: Double, to: Double) {
        Self.add(from: from, to: to, to: &holes)
    }

    /// Takes back what was handed to the engine but never written down, because the listening went elsewhere.
    public mutating func remove(from: Double, to: Double) {
        guard to > from else { return }
        stretches = stretches.flatMap { stretch -> [ClosedRange<Double>] in
            guard stretch.lowerBound < to, stretch.upperBound > from else { return [stretch] }
            var left: [ClosedRange<Double>] = []
            if stretch.lowerBound < from { left.append(stretch.lowerBound ... from) }
            if stretch.upperBound > to { left.append(to ... stretch.upperBound) }
            return left
        }
    }

    /// How far what was said is known without a gap from `time` on: `time` itself when it was not listened to.
    /// - Parameter passingHoles: whether a part the live stream had nothing in counts as listened to.
    public func knownUntil(from time: Double, passingHoles: Bool = false) -> Double {
        var reached = time
        while let further = (passingHoles ? stretches + holes : stretches)
            .last(where: { $0.lowerBound <= reached + Self.seam && $0.upperBound > reached })?.upperBound {
            reached = further
        }
        return reached
    }

    public mutating func removeAll() {
        stretches = []
        holes = []
    }

    private static func add(from: Double, to: Double, to ranges: inout [ClosedRange<Double>]) {
        guard to > from else { return }
        var low = from, high = to
        ranges.removeAll { range in
            guard range.lowerBound <= high + seam, range.upperBound >= low - seam else { return false }
            low = min(low, range.lowerBound)
            high = max(high, range.upperBound)
            return true
        }
        let place = ranges.firstIndex { $0.lowerBound > low } ?? ranges.count
        ranges.insert(low ... high, at: place)
    }
}
