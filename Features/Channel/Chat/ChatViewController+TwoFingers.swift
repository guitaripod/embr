import UIKit
import EmbrCore
import MidgarCore

/// The fingers on a chat at one time. A message's own tap hears only the finger that landed on it, so of two fingers on
/// two messages each would count as a tap there and open an emote or a link; the chat asks here whether a finger had
/// company before it lets a message answer.
@MainActor
final class ChatTouches {
    private let live = NSHashTable<UITouch>.weakObjects()
    private(set) var areTwo = false

    /// Notes a finger as it lands. One that lands alone begins anew.
    func add(_ touch: UITouch) {
        let others = live.allObjects.filter { $0 !== touch && $0.phase != .ended && $0.phase != .cancelled }
        areTwo = !others.isEmpty
        live.removeAllObjects()
        (others + [touch]).forEach(live.add)
    }
}

/// Two fingers on the chat open the composer straight on the emotes, by a tap or by pulling the chat up, where one finger
/// opens it on the letters. On the Overlay card two fingers move and fade the card, so there the chat leaves them alone.
extension ChatViewController {
    private var gestures: FullscreenGestures { SettingsStore.shared.current.fullscreenGestures }

    /// Whether two fingers are the chat's here: wherever its composer rests at the foot and the viewer can write.
    private var takesTwoFingers: Bool { canCompose && composerDock == .foot }

    /// Whether the fingers now on the chat are a pair, so no message answers either of them: at the foot they open the
    /// emotes, and on the Overlay card they fade it.
    var fingersAreAPair: Bool { touches.areTwo && (composerDock != .foot || takesTwoFingers && gestures.chatTwoFingerTap) }

    func makeEmoteTap() -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tappedWithTwoFingers))
        tap.numberOfTouchesRequired = 2
        tap.cancelsTouchesInView = false
        tap.delegate = self
        return tap
    }

    @objc private func tappedWithTwoFingers() {
        openEmotesFromTap()
    }

    /// Opens the emotes, also from the letters and from a chat that is read back; with the emotes already up it puts
    /// them away, as one finger does.
    @discardableResult
    func openEmotesFromTap() -> Bool {
        guard takesTwoFingers, gestures.chatTwoFingerTap, !searchField.isFirstResponder else { return false }
        Haptics.impact(.soft)
        guard !composer.showsEmotes else {
            foldComposerAhead()
            view.endEditing(true)
            return false
        }
        MidgarLog.info("emotes opened by a two-finger tap", category: .chat)
        focusComposer(emotes: true)
        return true
    }

    /// Whether the pull under way has had two fingers on it. Fingers seldom leave together, so one that lifts first does
    /// not take the emotes back.
    func notePullFingers() {
        guard !pullHadTwoFingers, collectionView.panGestureRecognizer.numberOfTouches > 1 else { return }
        pullHadTwoFingers = true
    }

    var pullOpensEmotes: Bool { pullHadTwoFingers && gestures.chatTwoFingerPull }
}
