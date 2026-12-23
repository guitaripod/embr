import Foundation

/// Tells when the picture that plays was filmed.
///
/// AVPlayer says so at once while a picture plays on, but for a moment after its speed changed, it paused or it jumped it
/// holds whoever asks for 50 to 120 ms (measured on an iPad Pro, December 2026), which on the main thread is a dropped
/// touch and a stuttering scroll. For that moment this counts on from the last answer instead of asking.
public struct PictureClock: Sendable {
    /// What the player does. After a change of it the player is slow to answer.
    public struct Motion: Sendable, Equatable {
        public let rate: Float
        public let isPlaying: Bool

        public init(rate: Float, isPlaying: Bool) {
            self.rate = rate
            self.isPlaying = isPlaying
        }
    }

    private struct Answer {
        let date: Date
        let position: Double
    }

    /// How many seconds after a change the player is left alone.
    static let settling = 0.4

    private var motion: Motion?
    private var changedAt = -Double.infinity
    private var last: Answer?

    public init() {}

    /// When the picture was filmed that is at `position` now, by asking the player with `ask` where it answers at once.
    public mutating func date(in motion: Motion, now: Double, position: () -> Double, ask: () -> Date?) -> Date? {
        if motion != self.motion {
            self.motion = motion
            settle(from: now)
        }
        if let last, now - changedAt < Self.settling {
            let passed = position() - last.position
            if passed.isFinite { return last.date.addingTimeInterval(passed) }
        }
        last = ask().map { Answer(date: $0, position: position()) }
        return last?.date
    }

    /// The picture starts to jump.
    public mutating func settle(from now: Double) {
        changedAt = now
    }

    /// The picture landed after a jump, maybe beyond a gap in the stream, so the last answer says nothing about it.
    public mutating func forget() {
        last = nil
    }
}
