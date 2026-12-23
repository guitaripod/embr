import AVFoundation
import EmbrCore
import MidgarCore

/// Playing a few seconds farther behind live for the subtitles, on a device that needs longer to write them than the
/// stream is behind by itself.
extension HLSVideoPlayer {
    /// Whether the picture's distance to live can be chosen: Hyper is there to be near, and a TV plays the stream as it
    /// comes.
    var keepsDistance: Bool { !pinsVariant && !routesToTV }

    /// Asks for the picture to play at least `seconds` behind live from here on, or as near as it does by itself.
    func need(_ seconds: Double?) {
        guard seconds != pace.needed else { return }
        pace.needed = seconds
        let offset = CMTime(seconds: ownOffset + pace.added, preferredTimescale: 600)
        guard let item = currentItem, item.configuredTimeOffsetFromLive.isNumeric, item.configuredTimeOffsetFromLive > offset else { return }
        item.configuredTimeOffsetFromLive = offset
    }

    /// Looks at how far behind live the picture plays, nil while that cannot be said, and sets how fast it plays until the
    /// next look.
    func keepDistance(at latency: TimeInterval?) {
        let before = pace.rate
        if let latency, keepsDistance, player.timeControlStatus == .playing {
            pace.look(at: latency, nearest: latency - secondsToEnd)
        } else {
            pace.rest()
        }
        guard pace.rate != before else { return }
        applyRate()
        MidgarLog.info(String(format: "HLS pace %.2f, %.1f s behind live, needs %.1f", pace.rate, latency ?? 0, pace.needed ?? 0), category: .playback)
    }

    /// Takes in that the picture goes to live, and says how many seconds before the live end of what can be played that is.
    func placeBeforeEnd() -> Double {
        guard keepsDistance else { return 0 }
        let added = pace.place()
        applyRate()
        guard added > 0, let goal = pace.goal, let item = currentItem, let date = item.currentDate() else { return 0 }
        return max(0, goal - (Date().timeIntervalSince(date) - secondsToEnd))
    }

    /// How far the picture is from the live end of what can be played.
    private var secondsToEnd: Double {
        guard let item = currentItem, let end = item.seekableTimeRanges.last?.timeRangeValue.end, end.isNumeric else { return 0 }
        return (end - item.currentTime()).seconds
    }
}
