import MidgarCore
import UIKit

extension VideoViewController {
    /// Judged on the window, not on this view, which may be a small player inside a page.
    var usesTabletLayout: Bool {
        OrientationCoordinator.usesTabletLayout(for: view.window?.bounds.size ?? view.bounds.size)
    }

    func setImmersiveState(_ immersive: Bool) {
        guard immersive != isImmersive else { return }
        isImmersive = immersive
        overlay.setFullscreen(immersive)
    }

    /// The phone goes fullscreen by turning to landscape. An iPad window cannot be rotated from
    /// inside, so there the hosting channel page (or, for a video pushed on its own, this
    /// controller) hides its chrome instead.
    func toggleFullscreen() {
        guard !usesTabletLayout else {
            if let onToggleFullscreen {
                onToggleFullscreen()
            } else {
                setStandaloneFullscreen(!isStandaloneFullscreen)
            }
            return
        }
        let goFullscreen = !OrientationCoordinator.isLandscape(view.window?.windowScene)
        OrientationCoordinator.phoneMask = [.portrait, .landscapeLeft, .landscapeRight]
        guard let scene = view.window?.windowScene else { return }
        view.window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        let target: UIInterfaceOrientationMask = goFullscreen ? .landscapeRight : .portrait
        OrientationCoordinator.rotate(scene, to: target) { error in
            MidgarLog.notice("fullscreen rotate failed: \(error.localizedDescription)", category: .ui)
        }
    }

    /// Pushed on its own (a past broadcast or clip) rather than embedded in a channel page.
    var isStandalone: Bool {
        parent is UINavigationController
    }

    /// Fullscreen for a video pushed on its own on iPad: the navigation bar and status bar go,
    /// and the video fills the window.
    func setStandaloneFullscreen(_ fullscreen: Bool) {
        guard fullscreen != isStandaloneFullscreen else { return }
        isStandaloneFullscreen = fullscreen
        navigationController?.setNavigationBarHidden(fullscreen, animated: true)
        setImmersiveState(fullscreen)
        UIView.animate(withDuration: 0.25) {
            self.setNeedsStatusBarAppearanceUpdate()
            self.setNeedsUpdateOfHomeIndicatorAutoHidden()
        }
    }

    var restoredStandaloneImmersiveState: Bool {
        guard !usesTabletLayout else { return isStandaloneFullscreen }
        return OrientationCoordinator.isLandscape(view.window?.windowScene)
    }
}
