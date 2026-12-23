import EmbrCore
import UIKit

extension ChannelViewController {
    /// Takes the chat back with the picture when the viewer goes back in the stream.
    func followPicture(with chat: ChatViewController) {
        pastChat?.stop()
        pastChat = PastChatController(
            chat: chat,
            place: { [weak self] in self?.videoController?.pastPlace },
            goLive: { [weak self] in self?.videoController?.goLive() }
        )
        pastChat?.onPast = { [weak self] isPast in
            UIView.animate(withDuration: 0.2) { self?.events.setAhead(isPast) }
            if !isPast { self?.pastAnswerWatch?.stop() }
        }
        pastChat?.onMessages = { [weak self] in self?.pastAnswerWatch?.take($0) }
        pastChat?.update()
    }

    func wireRewind(of video: VideoViewController) {
        video.onRewind = { [weak self, weak video] in
            self?.pastChat?.update()
            self?.miniPlayer.setRewind(video?.overlay.rewind.display)
        }
        miniPlayer.onSkipBack = { [weak video] in
            Haptics.impact(.light)
            video?.skip(by: -VideoViewController.skip, flashes: false)
        }
        miniPlayer.onGoLive = { [weak video] in video.map { $0.videoOverlayDidTapLive($0.overlay) } }
        miniPlayer.rewindChoices = { [weak video] in video.map { $0.videoOverlayRewindChoices($0.overlay) } ?? [] }
        video.overlay.onNotice = { [weak self, weak video] in self?.miniPlayer.setNotice(video?.overlay.notice) }
        miniPlayer.setNotice(video.overlay.notice)
    }
}
