import Foundation

/// Tells when the picture that plays was filmed.
///
/// AVPlayer says so at once while a picture plays on, but for a moment after its speed changed, it paused or it jumped it
/// holds whoever asks for 50 to 120 ms (measured on an iPad Pro, December 2026), which on the main thread is a dropped
/// touch and a stuttering scroll. For that moment this counts on from the last answer instead of asking.
///
/// While an Apple TV plays and the app is not in front, AVPlayer goes on telling where the picture is but gives the same
/// date over and over (iOS 18.7, January 2027), so a date that stands still under a picture that moves is counted on from
/// too. Taken at its word, it had a TV that played at live brought back to live again and again.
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
    /// What the player said before the picture went to another screen.
    private var outdated: Date?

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
        guard let date = ask() else {
            last = nil
            return nil
        }
        guard !isSame(date, outdated) else { return nil }
        outdated = nil
        let position = position()
        if let last, isSame(date, last.date) {
            let passed = position - last.position
            if passed.isFinite { return last.date.addingTimeInterval(passed) }
        }
        last = Answer(date: date, position: position)
        return date
    }

    private func isSame(_ date: Date, _ other: Date?) -> Bool {
        other.map { abs(date.timeIntervalSince($0)) < 0.001 } ?? false
    }

    /// The picture starts to jump.
    public mutating func settle(from now: Double) {
        changedAt = now
    }

    /// The picture landed after a jump, maybe beyond a gap in the stream, so the last answer says nothing about it.
    public mutating func forget() {
        last = nil
    }

    /// Another screen took the picture, which counts its positions from somewhere else. Until the player says something
    /// new, nothing is known.
    public mutating func changeScreen() {
        outdated = last?.date ?? outdated
        last = nil
    }
}
