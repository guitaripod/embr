import MediaPlayer
import UIKit

/// What one player shows on the lock screen, and what it hears from there and from the headphones. Several players can be
/// open at once, a stream beside a past broadcast or one in each window, but there is one lock screen: the player that
/// began last has it, hears its buttons alone, and leaves it to the one before when it goes.
@MainActor
final class NowPlayingCoordinator {
    enum Button {
        case play
        case pause
        case toggle
        case skip(forward: Bool)
    }

    private struct Place {
        weak var coordinator: NowPlayingCoordinator?
    }

    /// The players that have begun, the one on the lock screen last.
    private static var places: [Place] = []
    private static var targets: [(command: MPRemoteCommand, target: Any)] = []
    private static var shown: NowPlayingCoordinator? { places.last?.coordinator }

    private var press: (@MainActor (Button) -> Void)?
    private var info: [String: Any]?
    private var skips = (back: false, forward: false)
    private var isOn = false

    /// Takes the lock screen for a player that begins to play for the first time.
    func register(_ press: @escaping @MainActor (Button) -> Void) {
        guard self.press == nil else { return }
        self.press = press
        stepForward()
    }

    /// Tells the player on the lock screen that `button` was pressed.
    static func pressed(_ button: Button) {
        shown?.press?(button)
    }

    /// Whether the lock screen and the headphones can move what plays, ten seconds at a time.
    func offerSkips(back: Bool, forward: Bool) {
        skips = (back, forward)
        if Self.shown === self { showSkips() }
    }

    /// `isOn` is whether the player is to play, even while it waits for data.
    func update(
        title: String,
        artist: String?,
        isLive: Bool,
        elapsed: TimeInterval,
        duration: TimeInterval,
        isOn: Bool,
        isPlaying: Bool,
        rate: Float,
        artwork: MPMediaItemArtwork?
    ) {
        var info: [String: Any] = [MPMediaItemPropertyTitle: title]
        if let artist { info[MPMediaItemPropertyArtist] = artist }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        info[MPNowPlayingInfoPropertyIsLiveStream] = isLive
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? Double(rate) : 0.0
        if !isLive, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        }
        self.info = info
        let begins = isOn && !self.isOn
        self.isOn = isOn
        guard press != nil else { return }
        if begins || Self.shown == nil {
            stepForward()
        } else if Self.shown === self {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        }
    }

    func clear() {
        let hadIt = Self.shown === self
        press = nil
        info = nil
        isOn = false
        Self.places.removeAll { $0.coordinator == nil || $0.coordinator === self }
        guard let next = Self.places.last(where: { $0.coordinator?.isOn == true }) ?? Self.places.last else { return Self.leave() }
        if hadIt { next.coordinator?.stepForward() }
    }

    private func stepForward() {
        Self.places.removeAll { $0.coordinator == nil || $0.coordinator === self }
        Self.places.append(Place(coordinator: self))
        Self.listen()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        showSkips()
    }

    private func showSkips() {
        let center = MPRemoteCommandCenter.shared()
        for (command, offered) in [(center.skipBackwardCommand, skips.back), (center.skipForwardCommand, skips.forward)] where command.isEnabled != offered {
            command.isEnabled = offered
        }
    }

    private static func listen() {
        guard targets.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        for command in [center.skipBackwardCommand, center.skipForwardCommand] {
            command.preferredIntervals = [NSNumber(value: VideoViewController.skip)]
        }
        let buttons: [(MPRemoteCommand, Button)] = [
            (center.playCommand, .play), (center.pauseCommand, .pause), (center.togglePlayPauseCommand, .toggle),
            (center.skipBackwardCommand, .skip(forward: false)), (center.skipForwardCommand, .skip(forward: true)),
        ]
        targets = buttons.map { command, button in
            command.isEnabled = true
            return (command, command.addTarget { _ in
                MainActor.assumeIsolated { pressed(button) }
                return .success
            })
        }
    }

    private static func leave() {
        for (command, target) in targets { command.removeTarget(target) }
        targets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }
}
