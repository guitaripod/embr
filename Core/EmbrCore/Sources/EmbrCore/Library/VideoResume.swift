import Foundation

/// Where a past broadcast picks up again: a video left part way through starts a few seconds before the viewer left
/// it, one barely begun or all but finished starts from the beginning.
public nonisolated enum VideoResume {
    /// Less than this watched is a look, not a start, and leaves nothing to continue.
    public static let minimumWatched: TimeInterval = 30
    /// How far back from where the viewer left a resumed video starts, so they see the moment they left on.
    public static let rewind: TimeInterval = 5

    /// How close to the end counts as finished: two minutes of a broadcast (a tenth of a short highlight), or two
    /// percent of a long one, whose last minutes are usually its goodbyes.
    public static func finishMargin(duration: TimeInterval) -> TimeInterval {
        max(min(120, duration * 0.1), duration * 0.02)
    }

    public static func isFinished(position: TimeInterval, duration: TimeInterval) -> Bool {
        guard duration > 0, position.isFinite else { return false }
        return position >= duration - finishMargin(duration: duration)
    }

    /// Whether a video left at `position` is one to continue.
    public static func isInProgress(position: TimeInterval, duration: TimeInterval) -> Bool {
        guard position.isFinite, position >= minimumWatched else { return false }
        return duration <= 0 || !isFinished(position: position, duration: duration)
    }

    /// Where to start a video last left at `position`, or nil to start it from the beginning.
    public static func startPosition(saved position: TimeInterval?, duration: TimeInterval) -> TimeInterval? {
        guard let position, isInProgress(position: position, duration: duration) else { return nil }
        return max(0, position - rewind)
    }

    /// How much of the video has been watched, from 0 to 1, for the bar under its picture.
    public static func fraction(position: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0, position.isFinite else { return 0 }
        return min(max(position / duration, 0), 1)
    }

    /// What is left to watch, in seconds.
    public static func remaining(position: TimeInterval, duration: TimeInterval) -> TimeInterval {
        max(0, duration - max(0, position))
    }
}
