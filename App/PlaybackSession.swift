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

    /// Fires whenever the session starts, ends or changes hands, so the floating bar can catch up.
    let changes = PassthroughSubject<Void, Never>()

    /// Fires true while another player (the clips feed) silences the stream and false when it ends,
    /// so a channel page still in the stack can mute its own player too.
    let suppression = PassthroughSubject<Bool, Never>()

    private(set) var channel: Channel?
    private(set) var player: VideoViewController?
    /// The window whose floating bar carries the stream, so a second main window on iPad leaves it alone.
    private(set) weak var scene: UIWindowScene?

    /// Whether the clips feed is holding every live stream quiet, floated or still on its page.
    private(set) var isSuppressedForClips: Bool = false

    private var pausedForOtherPlayer = false

    var isRunning: Bool { player != nil }

    /// Takes a player whose page is going away, so the stream keeps playing in the floating bar.
    /// A player that has nothing left to play, or has given up, is refused and torn down by its page.
    @discardableResult
    func adopt(_ player: VideoViewController, channel: Channel, in scene: UIWindowScene? = nil) -> Bool {
        guard player.canHandOff else { return false }
        if let existing = self.player, existing !== player {
            stop()
        }
        self.player = player
        self.channel = channel
        self.scene = scene
        player.beginSessionOwnership()
        changes.send()
        return true
    }

    /// Hands the player back to a channel page for `id`, or nothing when another channel is playing.
    /// The page reattaches it and its own controls come back.
    func takePlayer(for id: String) -> VideoViewController? {
        guard channel?.id == id, let player else { return nil }
        clear()
        player.endSessionOwnership()
        player.setMiniPlayerMode(false)
        return player
    }

    func stop() {
        guard let player else { return }
        if let channel { NowPlaying.shared.clear(channel.id) }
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
    /// brings it back when that ends, without losing the session.
    func setSuppressed(_ suppressed: Bool) {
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
        pausedForOtherPlayer = false
        changes.send()
    }
}
