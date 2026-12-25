import AVFoundation
import UIKit

extension VideoViewController {
    /// What the player shows now, for the strip above it, in the coordinates of `strip`. A picture that is somewhere else,
    /// on a TV or in picture in picture, and one that is covered leave nothing to reflect.
    func reflectedPicture(in strip: UIView) -> ReflectedPicture {
        guard isViewLoaded, !didTeardownPlayer, !isMiniPlayer, let window = strip.window, player.view.window === window else { return .unchanged }
        guard !isAudioOnly, !isPiPActive, externalRoute == nil, !showingError, !adActive else { return .nothing }
        if let image = poster.image, poster.superview === player.view { return still(image, in: strip) }
        guard let hls = player as? HLSVideoPlayer else {
            return (player.view as? UIImageView)?.image.map { still($0, in: strip) } ?? .nothing
        }
        let layer = hls.playerView.playerLayer
        guard !hls.isPictureInPictureActive, hls.floating?.isRunning != true, layer.isReadyForDisplay,
              let item = hls.currentItem, item.status == .readyToPlay else { return .unchanged }
        return .stream(item, hls.playerView.convert(layer.videoRect, to: strip))
    }

    private func still(_ image: UIImage, in strip: UIView) -> ReflectedPicture {
        guard image.size.width > 0, image.size.height > 0 else { return .nothing }
        return .still(image, player.view.convert(AVMakeRect(aspectRatio: image.size, insideRect: player.view.bounds), to: strip))
    }
}
