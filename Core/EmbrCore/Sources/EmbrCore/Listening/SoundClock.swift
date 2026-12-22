import Foundation

/// Tells when a word was said. A speech engine counts the seconds of sound it was given, and the sound has holes: an ad
/// is left out, a segment is lost, the viewer goes back. Each stretch without a hole is an anchor that ties the
/// engine's count to the stream's clock.
public struct SoundClock: Sendable, Equatable {
    private struct Anchor: Sendable, Equatable {
        let heard: Double
        let said: Double
    }

    /// Sound further off than this from where the last stretch would put it begins a new one.
    private static let tolerance = 0.25
    private static let anchorLimit = 512

    private var anchors: [Anchor] = []
    /// Seconds of sound given to the engine so far.
    public private(set) var heard = 0.0

    public init() {}

    /// Notes that `seconds` of sound said at `said` went to the engine.
    public mutating func add(_ seconds: Double, saidAt said: Double) {
        if anchors.isEmpty || abs(time(at: heard) - said) > Self.tolerance {
            anchors.append(Anchor(heard: heard, said: said))
            if anchors.count > Self.anchorLimit { anchors.removeFirst(anchors.count - Self.anchorLimit) }
        }
        heard += seconds
    }

    /// The stream's time of the sound the engine heard `seconds` in.
    public func time(at seconds: Double) -> Double {
        guard let anchor = anchors.last(where: { $0.heard <= seconds }) ?? anchors.first else { return seconds }
        return anchor.said + seconds - anchor.heard
    }
}
