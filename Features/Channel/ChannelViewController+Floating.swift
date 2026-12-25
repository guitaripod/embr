import EmbrCore
import UIKit

/// The stream and its chat as they leave the page for the floating player and come back.
extension ChannelViewController {
    /// A page leaving the stack hands its live player to the floating bar rather than stopping it,
    /// so browsing continues with the stream still playing. The bar reopens this page on the same
    /// player when the viewer taps it.
    func handOffPlayback() -> Bool {
        guard let video = videoController, video.canHandOff, !StreamWindow.contains(navigationController?.view) else { return false }
        let session = PlaybackSession.Channel(
            id: channel.id,
            login: channel.broadcasterLogin,
            name: channel.broadcasterName,
            title: lastAppliedTitle ?? channel.title,
            avatar: avatarImage
        )
        let scene = navigationController?.view.window?.windowScene
        let chat = chatController.map { PlaybackSession.Chat(model: $0.viewModel, viewer: $0.currentUserLogin) } ?? chatTakenBack
        chatTakenBack = nil
        video.willMove(toParent: nil)
        video.view.removeFromSuperview()
        video.removeFromParent()
        videoController = nil
        guard PlaybackSession.shared.adopt(video, channel: session, chat: chat, in: scene) else {
            chat?.model.stop()
            video.endSessionOwnership()
            video.teardownPlayerIfNeeded()
            return false
        }
        return true
    }

    /// The chat that floated with the stream, when it is still the viewer's own; one of somebody who has signed out or in
    /// meanwhile ends here.
    func keptChat(for user: AuthenticatedUser?) -> ChatViewModel? {
        guard let chat = chatTakenBack else { return nil }
        chatTakenBack = nil
        guard chat.viewer == user?.login else {
            chat.model.stop()
            return nil
        }
        return chat.model
    }
}
