import UIKit
import MidgarCore

extension VideoViewController {
    @objc func handleSwipeDown(_ recognizer: UIPanGestureRecognizer) {
        let translation = recognizer.translation(in: view)
        switch recognizer.state {
        case .began:
            dragStartCenter = player.view.center
            Haptics.prepareImpact(.medium)
            onControlsVisibilityChanged?(false)
        case .changed:
            guard translation.y > 0 else { return }
            let damped = translation.y * 0.55
            player.view.center = CGPoint(x: dragStartCenter.x, y: dragStartCenter.y + damped)
            let progress = min(1, translation.y / 240)
            overlay.alpha = 1 - progress
        case .ended, .cancelled:
            let velocity = recognizer.velocity(in: view).y
            if translation.y > 120 || velocity > 800 {
                triggerPictureInPicture()
            }
            springBack()
            onControlsVisibilityChanged?(overlay.controlsVisible)
        default:
            break
        }
    }

    /// Picture in picture steps aside while chat's keyboard is up; see `HLSVideoPlayer.setPictureInPictureSuspended`.
    func setPictureInPictureSuspended(_ suspended: Bool) {
        (player as? HLSVideoPlayer)?.setPictureInPictureSuspended(suspended)
    }

    func triggerPictureInPicture() {
        Haptics.impact(.medium)
        if let hls = player as? HLSVideoPlayer, hls.canStartPictureInPicture {
            hls.startPictureInPicture()
        }
    }

    private func springBack() {
        let restore = {
            self.player.view.center = self.dragStartCenter
            self.overlay.alpha = self.viewerGateUp ? 0 : 1
        }
        if Motion.reduced {
            UIView.animate(withDuration: 0.2, animations: restore)
            return
        }
        UIView.animate(
            withDuration: 0.5,
            delay: 0,
            usingSpringWithDamping: 0.6,
            initialSpringVelocity: 0.8,
            options: [.allowUserInteraction],
            animations: restore
        )
    }
}
