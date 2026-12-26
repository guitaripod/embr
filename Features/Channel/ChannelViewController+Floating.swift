import EmbrCore
import UIKit

/// The stream and its chat as they leave the page for the floating player and come back.
extension ChannelViewController {
    /// The stream goes into the floating player as the way back begins, so the room the viewer comes back to is complete
    /// from its first frame. While a finger leads the way back the player stands there with a still and the page keeps the
    /// picture until the finger lets go. Without a transition the page hands the stream over once it is gone.
    func leaveWithPlayback() {
        guard goesOnAfterLeaving, let video = videoController, video.canHandOff else { return }
        video.beginSessionOwnership()
        guard let way = transitionCoordinator, !StreamWindow.contains(navigationController?.view) else { return }
        way.animate(alongsideTransition: { [weak self] way in
            UIView.performWithoutAnimation { _ = self?.handOffPlayback(underFinger: way.isInteractive) }
        }, completion: { [weak self] way in
            if way.isCancelled { self?.stayWithPlayback() }
        })
        way.notifyWhenInteractionChanges { [weak self] way in
            guard let self else { return }
            if way.isCancelled { stayWithPlayback() } else { letGoOfPicture() }
        }
    }

    /// Whether the viewer wants a stream to play on once its page is gone.
    private var goesOnAfterLeaving: Bool { SettingsStore.shared.current.leavingStream != .stop }

    /// A viewer who turned around half-way finds the stream where it was.
    func stayWithPlayback() {
        let session = PlaybackSession.shared
        if let video = videoController {
            guard session.isUnderFinger, session.player === video else { return }
            _ = session.take(for: channel.id)
        } else if hasHandedOff {
            hasHandedOff = false
            let taken = session.take(for: channel.id), video = taken?.player ?? makePlayer()
            install(video)
            pictureLeft?.removeFromSuperview()
            view.layoutIfNeeded()
            takeBack(taken?.chat)
            video.setFloatingChat(chatController)
        }
    }

    private func takeBack(_ chat: PlaybackSession.Chat?) {
        if chatController == nil {
            chatTakenBack = chat
            openChat()
        } else if let chat, chat.model !== chatController?.viewModel {
            chat.model.stop()
        }
    }

    /// Hands the page's live player and its chat to the floating bar rather than stopping them, so browsing continues with
    /// the stream still playing. The bar reopens this page on the same player when the viewer taps it.
    func handOffPlayback(underFinger: Bool = false) -> Bool {
        if letGoOfPicture() { return true }
        guard goesOnAfterLeaving, !hasHandedOff, let video = videoController, video.canHandOff, !StreamWindow.contains(navigationController?.view) else { return false }
        let session = PlaybackSession.Channel(
            id: channel.id,
            login: channel.broadcasterLogin,
            name: channel.broadcasterName,
            title: lastAppliedTitle ?? channel.title,
            avatar: avatarImage
        )
        let scene = navigationController?.view.window?.windowScene
        guard PlaybackSession.shared.adopt(video, channel: session, chat: chatToCarry, in: scene, underFinger: true) else { return false }
        if !underFinger { letGoOfPicture() }
        return true
    }

    private var chatToCarry: PlaybackSession.Chat? {
        guard let chat = chatController else { return chatTakenBack }
        return PlaybackSession.Chat(model: chat.viewModel, viewer: chat.currentUserLogin, lines: chat.newestVisibleMessages(FloatingChatFeed.lines))
    }

    /// The finger that led the way back let go and the page goes. False when no finger did.
    @discardableResult
    private func letGoOfPicture() -> Bool {
        guard PlaybackSession.shared.isUnderFinger, let video = videoController, PlaybackSession.shared.player === video else { return false }
        let chat = chatToCarry
        UIView.performWithoutAnimation {
            takeOut(video)
            PlaybackSession.shared.arrive(with: chat)
        }
        return true
    }

    /// Takes the player off the page, which keeps what it showed standing in its place for as long as it is still seen.
    private func takeOut(_ video: VideoViewController) {
        if video.view.window != nil, let still = video.view.snapshotView(afterScreenUpdates: false) {
            still.frame = video.view.frame
            still.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            videoContainer.insertSubview(still, aboveSubview: video.view)
            pictureLeft = still
        }
        video.willMove(toParent: nil)
        video.view.removeFromSuperview()
        video.removeFromParent()
        videoController = nil
        chatTakenBack = nil
        hasHandedOff = true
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
