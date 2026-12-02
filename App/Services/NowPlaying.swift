import UIKit
import Combine
import EmbrCore

/// The channel on screen right now, so the sidebar can offer the way back to it and mark it.
@MainActor
final class NowPlaying {
    static let shared = NowPlaying()

    let changes = PassthroughSubject<ChannelInfo?, Never>()
    private(set) var channel: ChannelInfo?

    func show(_ channel: ChannelInfo) {
        guard self.channel?.id != channel.id else { return }
        self.channel = channel
        changes.send(channel)
    }

    /// Clears the row only when the page that owned it is the one going away, so pushing a video
    /// over a channel does not drop the channel the viewer is still listening to.
    func clear(_ id: String) {
        guard channel?.id == id else { return }
        channel = nil
        changes.send(nil)
    }
}
