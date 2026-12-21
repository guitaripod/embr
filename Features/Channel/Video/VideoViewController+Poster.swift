import MidgarCore
import UIKit

/// The stream's own picture, standing in the player from the moment the page opens until the stream's first frame, so a
/// channel never opens on black.
extension VideoViewController {
    /// Puts `image` up, or does nothing once the stream has shown a frame. The picture is laid into the player's own view,
    /// so it moves with the player and goes when the player is replaced.
    func setPoster(_ image: UIImage) {
        guard !hasShownPicture, !isAudioOnly, !isMiniPlayer, streamActive, isViewLoaded else { return }
        if poster.superview !== player.view {
            poster.frame = player.view.bounds
            poster.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            poster.contentMode = .scaleAspectFit
            poster.isUserInteractionEnabled = false
            player.view.addSubview(poster)
        }
        poster.alpha = 1
        guard poster.image != nil else {
            poster.image = image
            return
        }
        poster.reveal(image)
    }

    /// The stream has a frame of its own: the poster fades into it and is let go.
    func pictureBecameReady() {
        guard !hasShownPicture else { return }
        hasShownPicture = true
        let waited = Int((CACurrentMediaTime() - openedAt) * 1000)
        MidgarLog.info("first frame \(waited) ms after opening, \(poster.image == nil ? "nothing" : "the stream's picture") standing in", category: .playback)
        dropPoster(animated: true)
    }

    func dropPoster(animated: Bool) {
        guard poster.superview != nil else { return }
        let remove = { [poster] in
            poster.removeFromSuperview()
            poster.image = nil
        }
        guard animated, view.window != nil else {
            remove()
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { [poster] in
            poster.alpha = 0
        } completion: { _ in
            remove()
        }
    }
}
