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
        let before = pace.rate, ahead = secondsToEnd ?? 0
        if let latency, keepsDistance, player.timeControlStatus == .playing {
            pace.look(at: latency, nearest: latency - ahead)
        } else {
            pace.rest()
        }
        guard pace.rate != before else { return }
        applyRate()
        MidgarLog.info(String(format: "HLS pace %.2f, %.1f s behind live, needs %.1f, %.1f s ahead", pace.rate, latency ?? 0, pace.needed ?? 0, ahead), category: .playback)
    }

    /// Runs twice a second while the picture moves, so that one that plays faster than normal eases off before the newest
    /// there is, and plays on as fast once there is more.
    func easeOff() {
        guard isGrowing, let ahead = secondsToEnd else { return }
        pace.easeOff(with: ahead)
        guard player.defaultRate != Float(pace.rate) else { return }
        applyRate()
        MidgarLog.info(String(format: "HLS pace %.2f with %.1f s ahead", pace.rate, ahead), category: .playback)
    }

    /// Whether more is still being written of what plays, as of a stream and its running recording.
    var isGrowing: Bool { currentItem?.status == .readyToPlay && currentItem?.duration.isIndefinite == true }

    /// Takes in that the picture goes to live, and says how many seconds before the live end of what can be played that is.
    func placeBeforeEnd() -> Double {
        guard keepsDistance else { return 0 }
        let added = pace.place()
        applyRate()
        guard added > 0, let goal = pace.goal, let date = pictureDate else { return 0 }
        return max(0, goal - (Date().timeIntervalSince(date) - (secondsToEnd ?? 0)))
    }

    /// How far the picture is from the live end of what can be played, nil while that is not known.
    var secondsToEnd: Double? {
        guard let item = currentItem, let end = item.seekableTimeRanges.last?.timeRangeValue.end, end.isNumeric else { return nil }
        return (end - item.currentTime()).seconds
    }

    /// How many seconds from the picture on the player has loaded without a hole.
    var secondsLoaded: Double {
        guard let item = currentItem else { return 0 }
        let now = item.currentTime(), ends = item.loadedTimeRanges.map(\.timeRangeValue.end).filter(\.isNumeric)
        return ends.first { $0 > now }.map { ($0 - now).seconds } ?? 0
    }
}
