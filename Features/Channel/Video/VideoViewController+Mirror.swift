import UIKit

/// The mirror the player's picture stands in.
extension VideoViewController {
    func installMirror() {
        mirror.frame = view.bounds
        mirror.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(mirror)
        installPlayerView()
    }

    func installPlayerView() {
        let playerView = player.view
        playerView.frame = mirror.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mirror.addSubview(playerView)
    }

    /// Whether the picture is drawn a second time above its top edge, for the page to blur behind the status bar.
    func setReflecting(_ on: Bool) {
        guard on != mirror.isReflecting else { return }
        mirror.isReflecting = on
    }
}
