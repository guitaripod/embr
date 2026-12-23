import AVFoundation
import EmbrCore
import QuartzCore

/// The stream's own time for the picture that plays.
extension HLSVideoPlayer {
    /// When the picture that plays was filmed, nil while the stream does not say. Read this and never `currentDate()`,
    /// which holds the main thread right after every pause, jump and change of speed.
    var pictureDate: Date? {
        guard let item = currentItem, item.status == .readyToPlay else { return nil }
        let motion = PictureClock.Motion(rate: player.rate, isPlaying: player.timeControlStatus == .playing)
        return clock.date(in: motion, now: CACurrentMediaTime(), position: { item.currentTime().seconds }, ask: { item.currentDate() })
    }

    /// Sends the picture to `time` in what plays.
    func jump(to time: CMTime) {
        clock.settle(from: CACurrentMediaTime())
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }
}
