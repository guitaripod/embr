import Foundation

/// How much of each clip was actually played, read from the player's position as it is sampled.
/// A step forward no longer than `longestStep` counts as watching, so a seek, a scrub or a jump to
/// the end adds nothing; a clip is completed only when playback itself reaches the last
/// `endMargin` seconds. The seconds stop at the clip's length however often it loops.
public struct ClipWatchTally: Sendable, Equatable {
    public struct Watch: Sendable, Equatable {
        public var seconds: Double
        public var completed: Bool

        public init(seconds: Double = 0, completed: Bool = false) {
            self.seconds = seconds
            self.completed = completed
        }
    }

    private struct Entry: Sendable, Equatable {
        var last: Double
        var duration: Double
        var watch = Watch()
    }

    /// The largest jump between two samples still read as playback: the player reports about 20
    /// times a second at up to twice the speed, so a second leaves room for a stall in the sampling.
    public static let longestStep: Double = 1
    /// How close to the end playback has to reach for the clip to count as watched to the end.
    public static let endMargin: Double = 0.35

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Takes one sample of a clip's position.
    public mutating func note(clipID: String, current: Double, duration: Double) {
        guard current.isFinite, current >= 0 else { return }
        let length = duration.isFinite ? max(duration, 0) : 0
        guard var entry = entries[clipID] else {
            entries[clipID] = Entry(last: current, duration: length)
            return
        }
        entry.duration = max(entry.duration, length)
        let step = current - entry.last
        if step > 0, step <= Self.longestStep {
            entry.watch.seconds += step
            if entry.duration > 0 {
                entry.watch.seconds = min(entry.watch.seconds, entry.duration)
                if current >= entry.duration - Self.endMargin { entry.watch.completed = true }
            }
        }
        entry.last = current
        entries[clipID] = entry
    }

    /// What was watched of a clip so far, without forgetting it.
    public func peek(_ clipID: String) -> Watch {
        entries[clipID]?.watch ?? Watch()
    }

    /// What was watched of a clip, after which the clip starts again from nothing.
    public mutating func take(_ clipID: String) -> Watch {
        entries.removeValue(forKey: clipID)?.watch ?? Watch()
    }
}
