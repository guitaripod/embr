import EmbrCore
import MidgarCore
import UIKit

/// Play and pause from wherever the viewer asks for them, the picture's own button, a bar, the keyboard, the lock screen or
/// the headphones, and standing still for another player of the window.
extension VideoViewController {
    var isHeld: Bool { goesOnAfterHold != nil }

    /// Stands still for another player of its window, unless nothing plays or is about to, or picture in picture shows it
    /// anyway. False when it did not have to.
    func hold() -> Bool {
        guard !isHeld, streamActive, currentState.isOn || isComing, !isPiPActive else { return false }
        setStreamActive(false)
        goesOnAfterHold = true
        MidgarLog.info("playback stands still for another player", category: .playback)
        return true
    }

    func release() {
        guard let goesOn = goesOnAfterHold else { return }
        goesOnAfterHold = nil
        if goesOn { setStreamActive(true) }
    }

    /// Has the others of its window stand still for it. True when it stood still itself and goes on by that alone.
    @discardableResult
    func takeTurn() -> Bool {
        let stoodStill = isHeld
        if stoodStill { goesOnAfterHold = true }
        PlayerTurns.take(self)
        return stoodStill
    }

    func togglePlayPause() {
        currentState.isOn ? player.pause() : playOn()
    }

    /// Goes on for its viewer: live at live, a past broadcast that is over from its start, and what gave up tries again.
    func playOn() {
        guard !takeTurn() else { return }
        if overlay.isShowingNotice { return videoOverlayDidTapRetry(overlay) }
        if currentState == .ended, isSeekableSource { player.seek(to: 0) } else { catchUpWithLive() }
        player.play()
    }
}
