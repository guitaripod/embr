import AVKit
import UIKit
import MidgarCore

extension VideoViewController: @MainActor AVPictureInPictureControllerDelegate {
    /// Brings a stream playing in picture in picture back into its own player once the viewer is looking at its page
    /// again, back from another app or back on the page, so the picture never floats over the empty player it left.
    /// Control Center or a notification pulled down over the page leaves it floating.
    func reclaimPictureInPicture(on moment: String) {
        guard isPiPActive, let hls = player as? HLSVideoPlayer, hls.isPictureInPictureActive,
              view.window?.windowScene?.activationState == .foregroundActive else { return }
        MidgarLog.info("PiP back in its player on \(moment)", category: .playback)
        hls.stopPictureInPicture()
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        MidgarLog.error("PiP failed: \(error.localizedDescription)", category: .playback)
        guard isPiPActive else {
            (player as? HLSVideoPlayer)?.floatingCalledOff()
            return
        }
        pictureInPictureControllerDidStopPictureInPicture(pictureInPictureController)
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isPiPActive = true
        overlay.setPictureInPictureActive(true)
        overlay.hideControls()
        (player as? HLSVideoPlayer)?.floatingBegan()
        setImmersiveState(false)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        (player as? HLSVideoPlayer)?.floatingOpened()
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        (player as? HLSVideoPlayer)?.floatingLands()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isPiPActive = false
        (player as? HLSVideoPlayer)?.floatingEnded()
        settleFloating()
        overlay.setPictureInPictureActive(false)
        setImmersiveState(hostImmersiveState?() ?? restoredStandaloneImmersiveState)
        if pendingAudioOnlyOnPiPStop {
            pendingAudioOnlyOnPiPStop = false
            if isAudioOnly { enterAudioOnlyPlayback() }
        }
        if view.window == nil { teardownPlayerIfNeeded() }
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        let host = parent ?? self
        if let presented = host.presentedViewController {
            presented.dismiss(animated: false)
        }
        if let nav = host.navigationController,
           nav.topViewController !== host,
           nav.viewControllers.contains(host) {
            nav.popToViewController(host, animated: false)
        }
        completionHandler(true)
    }
}
