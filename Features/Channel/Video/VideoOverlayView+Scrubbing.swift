import EmbrCore
import UIKit

extension VideoOverlayView {
    @objc func scrubBegan() {
        isScrubbing = true
        cancelAutoHide()
        delegate?.videoOverlayDidBeginScrubbing(self)
        if isLive { liveScrubBegan() }
        UIView.animate(withDuration: 0.15) { self.applyCenterButtonVisibility() }
    }

    @objc func scrubChanged() {
        guard !isLive else { return liveScrubChanged() }
        currentTimeLabel.text = Self.formatTime(TimeInterval(scrubber.value) * knownDuration)
    }

    @objc func scrubEnded() {
        isScrubbing = false
        UIView.animate(withDuration: 0.2) { self.applyCenterButtonVisibility() }
        if isLive {
            liveScrubEnded()
        } else if knownDuration > 0 {
            delegate?.videoOverlay(self, didCommitScrubTo: TimeInterval(scrubber.value) * knownDuration)
        }
        scheduleAutoHide()
    }

    func isScrubberTouch(_ touch: UITouch) -> Bool {
        guard !scrubRow.isHidden, let touched = touch.view else { return false }
        return touched === scrubber || touched.isDescendant(of: scrubRow)
    }

    func setSeekable(_ seekable: Bool) {
        isSeekable = seekable
        scrubRow.isHidden = !seekable
        speedButton.isHidden = !seekable
    }

    func setProgress(_ progress: PlaybackProgress) {
        guard isSeekable, !isScrubbing else { return }
        knownDuration = progress.duration
        scrubber.isEnabled = progress.duration > 0
        durationLabel.text = Self.formatTime(progress.duration)
        currentTimeLabel.text = Self.formatTime(progress.current)
        if progress.duration > 0 {
            scrubber.value = Float(min(1, max(0, progress.current / progress.duration)))
        }
    }

    func setSpeed(_ text: String?) {
        var config = speedButton.configuration ?? .plain()
        config.title = text
        config.attributedTitle = text.map {
            var attr = AttributedString($0)
            attr.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
            return attr
        }
        config.imagePadding = 3
        speedButton.configuration = config
    }

    func flashSeek(seconds: Int, forward: Bool) {
        seekFlashLabel.text = (forward ? "+" : "−") + String(localized: "\(seconds)s")
        seekFlashCenterX?.constant = (forward ? 1 : -1) * room.layoutFrame.width * 0.28
        seekFlashLabel.layer.removeAllAnimations()
        seekFlashLabel.alpha = 1
        UIView.animate(withDuration: 0.45, delay: 0.2, options: [.curveEaseOut]) {
            self.seekFlashLabel.alpha = 0
        }
    }

    static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
