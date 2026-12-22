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
        video.onRewind = { [weak self] in self?.pastChat?.update() }
    }
}
