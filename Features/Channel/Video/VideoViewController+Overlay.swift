import AVKit
import UIKit
import EmbrCore
import MidgarCore

extension VideoViewController: VideoOverlayViewDelegate {
    func videoOverlayDidTapBack(_ overlay: VideoOverlayView) {
        dismissSelf()
    }

    func videoOverlayDidTapPlayPause(_ overlay: VideoOverlayView) {
        Haptics.impact(.light)
        switch currentState {
        case .playing, .buffering, .loading:
            player.pause()
        case .ended where isSeekableSource:
            player.seek(to: 0)
            player.play()
        default:
            catchUpWithLive()
            player.play()
        }
    }

    func videoOverlayDidTapQuality(_ overlay: VideoOverlayView, from sourceView: UIView) {
        Haptics.selection()
        presentQualityPicker(from: sourceView)
    }

    func videoOverlayDidTapPictureInPicture(_ overlay: VideoOverlayView) {
        triggerPictureInPicture()
    }

    func videoOverlayDidTapRetry(_ overlay: VideoOverlayView) {
        guard !didTeardownPlayer else { return }
        showingError = false
        recoveryAttempts = 0
        resolveAndLoad()
    }

    func videoOverlayDidTapMute(_ overlay: VideoOverlayView) {
        Haptics.impact(.light)
        isMuted.toggle()
        applyMute()
    }

    func videoOverlayDidTapFullscreen(_ overlay: VideoOverlayView) {
        toggleFullscreen()
    }

    func videoOverlayDidTapHyperLatency(_ overlay: VideoOverlayView) {
        presentHyperInfo()
    }

    func videoOverlayDidTapAdInfo(_ overlay: VideoOverlayView) {
        let info = AdInfoViewController()
        SheetShape.prepare(info, from: self)
        present(info, animated: true)
    }

    func videoOverlayDidTapSpeed(_ overlay: VideoOverlayView, from sourceView: UIView) {
        Haptics.selection()
        presentSpeedPicker(from: sourceView)
    }

    func videoOverlayDidBeginScrubbing(_ overlay: VideoOverlayView) {
        Haptics.prepareImpact()
        Haptics.selection()
    }

    func videoOverlay(_ overlay: VideoOverlayView, didCommitScrubTo seconds: TimeInterval) {
        Haptics.impact(.light)
        resumeTarget = nil
        player.seek(to: seconds)
        lastProgress = PlaybackProgress(current: seconds, duration: lastProgress.duration, isLive: lastProgress.isLive)
        updateNowPlaying()
    }

    func videoOverlay(_ overlay: VideoOverlayView, didDoubleTapForward forward: Bool) {
        if isImmersive, let onDoubleTapToggleChat {
            onDoubleTapToggleChat()
            return
        }
        Haptics.impact(.light)
        if isSeekable, isSeekableSource || isBehind || !forward {
            skip(by: forward ? Self.skip : -Self.skip)
        } else {
            overlay.toggleControls()
        }
    }
}

extension VideoViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipeDown else { return true }
        let velocity = swipeDown.velocity(in: view)
        return abs(velocity.y) > abs(velocity.x)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === swipeDown else { return true }
        return !overlay.isScrubberTouch(touch) && overlay.acceptsBackgroundTouch(touch)
    }
}

extension VideoViewController {
    func setBackButtonHidden(_ hidden: Bool) {
        overlay.setBackButtonHidden(hidden)
    }

    func setTopInset(_ inset: CGFloat) {
        overlay.setTopInset(inset)
    }

    /// Told whenever the player's controls come and go, so chrome a page floats over the picture can
    /// hide with them.
    var onControlsVisibilityChanged: ((Bool) -> Void)? {
        get { overlay.onControlsVisibilityChanged }
        set { overlay.onControlsVisibilityChanged = newValue }
    }
}
