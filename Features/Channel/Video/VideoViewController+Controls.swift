import AVFoundation
import UIKit
import EmbrCore

extension VideoViewController {
    /// Jumps a past broadcast or clip by `seconds`, clamped to its length.
    func skip(by seconds: TimeInterval) {
        guard isSeekableSource else { return }
        resumeTarget = nil
        let end = lastProgress.duration > 0 ? lastProgress.duration : .greatestFiniteMagnitude
        let target = max(0, min(lastProgress.current + seconds, end))
        player.seek(to: target)
        overlay.flashSeek(seconds: Int(abs(seconds)), forward: seconds > 0)
        lastProgress = PlaybackProgress(current: target, duration: lastProgress.duration, isLive: lastProgress.isLive)
        updateNowPlaying()
    }

    func toggleMute() {
        videoOverlayDidTapMute(overlay)
    }

    /// Fills the window with the picture, cropping what falls outside it, or fits all of it inside again. The web
    /// player keeps Twitch's own framing.
    func setPictureFills(_ fills: Bool) {
        guard let playerView = player.view as? HLSVideoPlayer.PlayerView else { return }
        let gravity: AVLayerVideoGravity = fills ? .resizeAspectFill : .resizeAspect
        guard playerView.playerLayer.videoGravity != gravity else { return }
        playerView.playerLayer.videoGravity = gravity
    }

    func presentSpeedPicker(from sourceView: UIView) {
        let rates: [Float] = [0.5, 1.0, 1.25, 1.5, 2.0]
        let sheet = UIAlertController(title: String(localized: "Playback Speed"), message: nil, preferredStyle: .actionSheet)
        for rate in rates {
            let title = rate == 1.0 ? String(localized: "Normal") : Self.rateText(rate)
            let action = UIAlertAction(title: title, style: .default) { [weak self] _ in
                self?.applyRate(rate)
            }
            action.setValue(rate == currentRate, forKey: "checked")
            sheet.addAction(action)
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView.bounds
        }
        present(sheet, animated: true)
    }

    private func applyRate(_ rate: Float) {
        currentRate = rate
        player.setRate(rate)
        overlay.setSpeed(rate == 1.0 ? nil : Self.rateText(rate))
    }

    private static func rateText(_ rate: Float) -> String {
        rate == rate.rounded() ? String(format: "%.0fx", locale: .current, rate) : String(format: "%gx", rate)
    }
}
