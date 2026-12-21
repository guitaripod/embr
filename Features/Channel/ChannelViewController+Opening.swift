import EmbrCore
import UIKit

/// How the page grows out of the picture that opened it (`StreamOpening`).
extension ChannelViewController {
    /// Where the player stands on the page, for the picture that opened it to land on; nil while no video shows.
    var pictureFrame: CGRect? {
        guard mode.showsVideo, !isVideoFullscreen else { return nil }
        view.layoutIfNeeded()
        let frame = videoContainer.convert(videoContainer.bounds, to: view)
        return frame.isEmpty ? nil : frame
    }

    /// A page opened without a picture (a link, the sidebar) asks Twitch for the stream's own, in case it arrives before
    /// the first frame does.
    func loadPoster(of stream: LiveStream) {
        guard openingPicture == nil, let video = videoController, !video.hasShownPicture,
              let url = stream.thumbnailURL(width: 960, height: 540) else { return }
        Task { [weak self, weak video] in
            guard let image = await ImageLoader.shared.image(for: url, targetScale: 2), let self, let video,
                  video === self.videoController else { return }
            video.setPoster(image)
        }
    }

    /// A page that opens out of a picture is built before it joins its navigation stack, when it takes itself for a window
    /// of its own and shows the player's back button. It is on the stack by now.
    func settleBackButton() {
        let shown = layoutState(for: view.bounds.size).showsOverlayBackButton
        guard let applied = appliedLayout, applied.showsOverlayBackButton != shown else { return }
        appliedLayout?.showsOverlayBackButton = shown
        videoController?.setBackButtonHidden(!shown)
    }

    /// The chat's list, message box and beam take several frames to build, and built as the page starts to grow out of its
    /// picture they stopped it where the eye is. They come in as it settles.
    func holdForOpening() async {
        guard opensFromPicture else { return }
        try? await Task.sleep(for: .milliseconds(350))
    }
}
