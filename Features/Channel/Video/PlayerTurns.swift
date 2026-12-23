import UIKit

/// One sound to a window. A player that comes on screen, or that the viewer has play, has the others of its window stand
/// still, a live stream under a past broadcast or one channel under another, and when it goes the one before goes on. A
/// channel's page has the turn even where it shows only its chat: whatever sounded under it would have no controls there.
/// What the viewer paused stays paused, and what floats in picture in picture plays on.
@MainActor
enum PlayerTurns {
    private struct Turn {
        weak var player: VideoViewController?
        weak var window: UIWindowScene?
        /// Whom the player stands still for.
        weak var holder: VideoViewController?
    }

    /// Everyone who was on screen, the newest last.
    private static var turns: [Turn] = []

    static func take(_ player: VideoViewController) {
        let window = player.view.window?.windowScene ?? turns.first { $0.player === player }?.window
        turns.removeAll { $0.player == nil || $0.player === player }
        player.release()
        guard let window else { return }
        turns.append(Turn(player: player, window: window))
        for index in turns.indices.dropLast() where turns[index].window === window {
            if turns[index].player?.hold() == true { turns[index].holder = player }
        }
    }

    static func leave(_ player: VideoViewController) {
        turns.removeAll { $0.player == nil || $0.player === player }
        let waiting = turns.indices.filter { turns[$0].player?.isHeld == true && (turns[$0].holder == nil || turns[$0].holder === player) }
        guard let last = waiting.last, let next = turns[last].player else { return }
        for index in waiting.dropLast() { turns[index].holder = next }
        turns[last].holder = nil
        next.release()
    }
}
