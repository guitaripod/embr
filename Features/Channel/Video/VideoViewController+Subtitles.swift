import AVFoundation
import UIKit

extension VideoViewController {
    /// The subtitles of a stream or a past broadcast, on a device that can write them. A clip has no sound track of its
    /// own to listen to.
    func makeSubtitles() -> SubtitleController? {
        if case .clip = source { return nil }
        guard let listening, canWriteSubtitles else { return nil }
        return SubtitleController(page: self, listening: listening)
    }

    private var canWriteSubtitles: Bool {
        #if DEBUG
        if ScreenshotRouter.option("Subtitles") != nil { return true }
        #endif
        return ListeningLanguages.isSupported
    }

    /// Where the picture is in this view while there is one large enough to read on: none during an ad, on sound alone,
    /// in the floating bar's thumbnail or in Twitch's own web player.
    var subtitlePicture: CGRect? {
        guard isViewLoaded, view.window != nil, !isAudioOnly, !adActive, !showingError, !(player is WebViewPlayer) else { return nil }
        let picture: CGRect
        if let face = player.view as? HLSVideoPlayer.PlayerView, !face.playerLayer.videoRect.isEmpty {
            picture = face.playerLayer.videoRect
        } else {
            picture = AVMakeRect(aspectRatio: CGSize(width: 16, height: 9), insideRect: player.view.bounds)
        }
        let visible = view.convert(picture, from: player.view).intersection(view.bounds)
        return visible.height >= SubtitleController.lowestPicture ? visible : nil
    }
}
