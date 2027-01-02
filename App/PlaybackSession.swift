import UIKit
import Combine
import EmbrCore

/// The stream that outlives its channel page. Going back to browsing hands the page's player here
/// instead of tearing it down, the floating bar keeps it playing over whatever room the viewer
/// moves to, and the next visit to the channel takes the same player back without a reload.
@MainActor
final class PlaybackSession {
    static let shared = PlaybackSession()

    struct Channel: Equatable {
        let id: String
        let login: String
        let name: String
        var title: String
        var avatar: UIImage?

        /// The page a floating bar reopens: a live channel with the details the bar already showed.
        var info: ChannelInfo {
            ChannelInfo(
                id: id,
                broadcasterLogin: login,
                broadcasterName: name,
                gameID: "",
                gameName: "",
                title: title,
                language: "",
                tags: [],
                isLive: true
            )
        }
    }

    /// The chat that goes along with the stream, still connected, and who reads it.
    struct Chat {
        let model: ChatViewModel
        let viewer: String?
        /// Its newest messages as the page showed them, so they stand in the floating bar from its first frame.
        var lines: [ChatMessage] = []
    }

    /// Fires whenever the session starts, ends or changes hands, so the floating bar can catch up.
    let changes = PassthroughSubject<Void, Never>()

    /// Fires true while another player (the clips feed) silences the stream and false when it ends,
    /// so a channel page still in the stack can mute its own player too.
    let suppression = PassthroughSubject<Bool, Never>()

    private(set) var channel: Channel?
    private(set) var player: VideoViewController?
    private(set) var chat: Chat?
    /// The window whose floating bar carries the stream, so a second main window on iPad leaves it alone.
    private(set) weak var scene: UIWindowScene?
    /// Whether the page the stream is leaving still shows it: a finger leads the way back and may yet turn around, so the
    /// floating bar stands ready with a still of it.
    private(set) var isUnderFinger = false

    /// Whether the clips feed is holding every live stream quiet, floated or still on its page.
    private(set) var isSuppressedForClips: Bool = false

    private var pausedForOtherPlayer = false

    /// The stream a TV is playing, on its page or floating. Everything else with a sound keeps to this device and quiet
    /// meanwhile, since the app has one way out for its sound and the TV has it.
    private(set) weak var onTV: VideoViewController?

    func note(_ player: VideoViewController?, onTVInPlaceOf former: VideoViewController) {
        if let player { onTV = player } else if onTV === former { onTV = nil }
    }

    var isRunning: Bool { player != nil }

    /// Takes a player whose page is going away, so the stream keeps playing in the floating bar.
    /// A player that has nothing left to play, or has given up, is refused and torn down by its page.
    /// - Parameter underFinger: the page keeps the picture until `arrive()`, or takes the stream back when the viewer stays.
    @discardableResult
    func adopt(_ player: VideoViewController, channel: Channel, chat: Chat? = nil, in scene: UIWindowScene? = nil, underFinger: Bool = false) -> Bool {
        guard player.canHandOff else { return false }
        if let existing = self.player, existing !== player {
            stop()
        }
        self.player = player
        self.channel = channel
        self.chat = chat
        self.scene = scene
        isUnderFinger = underFinger
        if !underFinger { chat?.model.settle() }
        player.beginSessionOwnership()
        changes.send()
        return true
    }

    /// The finger let go and the page is on its way out: the floating bar has the stream itself from here on, and the chat
    /// its page has by now.
    func arrive(with chat: Chat?) {
        guard isUnderFinger else { return }
        isUnderFinger = false
        self.chat = chat
        chat?.model.settle()
        changes.send()
    }

    /// Hands the player and its chat back to a channel page for `id`, or nothing when another channel is playing.
    /// The page reattaches them and its own controls come back, and ends the session's hold on the player once it has
    /// appeared.
    func take(for id: String) -> (player: VideoViewController, chat: Chat?)? {
        guard channel?.id == id, let player else { return nil }
        let chat = chat
        clear()
        player.setMiniPlayerMode(false)
        return (player, chat)
    }

    /// Gives the stream the chat of whoever signed in or out while it floats.
    func replaceChat(with chat: Chat) {
        guard player != nil else { return chat.model.stop() }
        self.chat?.model.stop()
        self.chat = chat
        player?.chatInStep = chat.model
        chat.model.start()
        changes.send()
    }

    func stop() {
        guard let player else { return }
        if let channel { NowPlaying.shared.clear(channel.id) }
        chat?.model.stop()
        clear()
        player.setMiniPlayerMode(false)
        player.teardownPlayerIfNeeded()
    }

    func update(title: String? = nil, avatar: UIImage? = nil) {
        guard channel != nil else { return }
        if let title { channel?.title = title }
        if let avatar { channel?.avatar = avatar }
        changes.send()
    }

    /// True while the viewer has audio alone: the bar shows the channel's avatar instead of a picture.
    var isAudioOnly: Bool { player?.isAudioOnly ?? false }

    var isPlaying: Bool { player?.currentState == .playing }

    /// Steps the stream's sound aside while another player owns the screen (the clips feed), and
    /// brings it back when that ends, without losing the session. A stream on a TV keeps its sound unless the viewer asks
    /// for the other player's.
    func setSuppressed(_ suppressed: Bool, evenOnTV: Bool = false) {
        guard !suppressed || onTV == nil || evenOnTV else { return }
        if suppressed != isSuppressedForClips {
            isSuppressedForClips = suppressed
            suppression.send(suppressed)
        }
        guard let player else { return }
        if suppressed {
            guard player.currentState == .playing else { return }
            pausedForOtherPlayer = true
            player.player.pause()
        } else if pausedForOtherPlayer {
            pausedForOtherPlayer = false
            player.player.play()
        }
    }

    private func clear() {
        player = nil
        channel = nil
        chat = nil
        isUnderFinger = false
        pausedForOtherPlayer = false
        changes.send()
    }
}
