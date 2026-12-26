import UIKit
import MidgarCore
import MidgarUI

extension ChatViewController {
    /// What holds the bottom of the chat right now: the open composer, the safe area while the composer is hidden over a
    /// full-screen picture, or nothing at all while it rests at the foot and the list runs to the screen's edge.
    enum Placement {
        case docked
        case folded
        case foot
    }

    /// Where the chat's foot is on its way between resting and writing.
    struct FootMotion {
        /// Runs while the composer waits for the keyboard to move.
        var wait: Task<Void, Never>?
        /// Whether the chat is laid out with its composer resting at the foot, which `placement` asks for ahead of time.
        var isLaid = false
        /// Runs while the keyboard carries the chat, and the rows wait for it to end.
        var settling: Task<Void, Never>?
        var heldSince: CFTimeInterval = 0
        var heldRows: ChatSnapshot?
        var returnsToNewest = false
    }

    /// Opens the composer above the keyboard, on the emote keyboard when asked; signed out it asks to log in instead.
    func focusComposer(emotes: Bool = false) {
        guard canCompose else {
            if isAnonymous { delegate?.chatViewControllerDidRequestLogin(self) }
            return
        }
        let began = CACurrentMediaTime()
        if foldsIdleComposer, !composerOpen {
            composerOpen = true
            applyComposerPlacement(animated: true)
        }
        if emotes {
            composer.beginWithEmotes()
        } else {
            _ = composer.becomeFirstResponder()
        }
        MidgarLog.info("composer opened in \(Int(((CACurrentMediaTime() - began) * 1000).rounded())) ms", category: .chat)
        if composerOpen, !composer.isEditing {
            composerOpen = false
            applyComposerPlacement(animated: true)
        }
    }

    /// VoiceOver keeps the composer in sight at the foot: a tap on the chat is how it opens there, and VoiceOver
    /// does not tap the chat.
    var foldsIdleComposer: Bool {
        switch composerDock {
        case .inline: hidesIdleComposer
        case .foot: !UIAccessibility.isVoiceOverRunning
        }
    }

    var placement: Placement {
        guard canCompose, foldsIdleComposer, !composerOpen else { return .docked }
        return composerDock == .foot ? .foot : .folded
    }

    /// Folded, the composer gives the chat's bottom edge to the foot, where the list runs to the screen's edge with its
    /// newest line just over it, or over the bar that stands there; open, the composer rides the keyboard and the chat
    /// ends at its top. The sign-in bar stays at the foot, the only way in to chat while signed out.
    func applyComposerPlacement(animated: Bool) {
        guard !isReadOnly else { return }
        if isAnonymous {
            let hidesBar = hidesIdleComposer || beamRunsForCheck
            guestBar.isHidden = hidesBar
            dockedBottom?.isActive = !hidesBar
            foldedBottom?.isActive = hidesBar
            updateBeam()
            return
        }
        if animated, composerDock == .foot, view.window != nil {
            awaitKeyboard()
            return
        }
        placeComposer()
        let opens = placement == .docked
        if opens { composer.isHidden = false }
        guard animated, view.window != nil, !Motion.reduced else {
            composer.alpha = opens ? 1 : 0
            composer.transform = .identity
            view.layoutIfNeeded()
            applyListInsets()
            if !opens { composer.isHidden = true }
            return
        }
        ComposerReveal.run(composer, opens: opens, layout: {
            self.view.layoutIfNeeded()
            self.applyListInsets()
        }, completion: { [weak self] in
            guard let self, self.placement != .docked else { return }
            self.composer.isHidden = true
        })
    }

    /// Sets what holds the chat's bottom for the placement, without laying anything out. Resting at the foot, the
    /// composer waits just under the keyboard's top edge, off the screen while there is no keyboard. Folded, the chat still
    /// ends over a keyboard that is up for the chat beside it or for the chat's own search.
    private func placeComposer() {
        let target = placement
        let waitsUnderKeyboard = composerDock == .foot && target == .foot
        let constraints: [(NSLayoutConstraint?, Bool)] = [
            (dockedBottom, target == .docked),
            (foldedBottom, target == .folded),
            (foldedOverKeyboard, target != .docked),
            (composerOverBars, target == .docked),
            (barOnFoot, target == .foot),
            (listAboveBar, target != .foot),
            (listToScreenBottom, target == .foot),
            (composerKeyboardBottom, !waitsUnderKeyboard),
            (composerUnderKeyboard, waitsUnderKeyboard)
        ]
        for (constraint, active) in constraints where !active { constraint?.isActive = false }
        for (constraint, active) in constraints where active { constraint?.isActive = true }
        foot.isLaid = target == .foot
        updateBeam()
    }

    /// At the foot the composer is carried by the keyboard: the chat's new bottom is set only once the keyboard says
    /// it is moving and laid out inside the keyboard's own animation, so the composer comes out from under the keyboard
    /// as it rises and goes back under it as it falls, never fading and never moving on its own. Nothing is laid out
    /// before then, so the composer cannot show at the screen's edge first.
    ///
    /// Going down, the keyboard speaks at once, or has just spoken when a swipe put it away. Coming up, it speaks 80 to
    /// 170 ms after the tap, so the chat waits for it through eight naps of the main thread, which a slow first
    /// keyboard cannot use up as it could a deadline. When none comes, as with a hardware keyboard, the composer moves
    /// on a short spring of its own, and the next one at once.
    private func awaitKeyboard() {
        foot.wait?.cancel()
        let opens = placement == .docked
        let isUp = keyboardAnchor?.isLifted == true
        if !opens, !isUp, let move = keyboardAnchor?.latestMove, move.isFresh {
            moveFoot(with: move)
            return
        }
        if opens { settleFoot(after: 1) }
        let naps = opens && !isUp && Self.keyboardComes ? 8 : 0
        foot.wait = Task { [weak self] in
            for _ in 0..<naps { try? await Task.sleep(for: .milliseconds(50)) }
            guard !Task.isCancelled, let self else { return }
            if naps > 0 {
                Self.keyboardComes = false
                MidgarLog.info("composer opened without a keyboard on screen", category: .chat)
            }
            self.moveFoot(with: nil)
        }
    }

    /// Whether the last composer that opened brought a keyboard onto the screen.
    private static var keyboardComes = true

    /// Joins the keyboard as it starts to move. A keyboard still going down has nothing to say to a composer waiting to
    /// open, while one that says it is down in no time at all is not coming, and the composer goes ahead without it.
    func keyboardMoves(_ move: KeyboardAnchorView.Move) {
        let isUp = keyboardAnchor?.isLifted == true
        if isUp { Self.keyboardComes = true }
        if move.duration > 0 { settleFoot(after: Self.travel) }
        guard foot.wait != nil, placement != .docked || isUp || move.duration == 0 else { return }
        moveFoot(with: move)
    }

    private func moveFoot(with move: KeyboardAnchorView.Move?) {
        foot.wait?.cancel()
        foot.wait = nil
        settleFoot(after: Self.travel)
        placeComposer()
        if placement == .docked {
            UIView.performWithoutAnimation {
                composer.isHidden = false
                composer.alpha = 1
                composer.transform = .identity
            }
        }
        let layout = {
            self.view.layoutIfNeeded()
            self.applyListInsets()
        }
        let done = { [weak self] (_: Bool) in
            guard let self, self.placement != .docked else { return }
            self.composer.isHidden = true
        }
        if let move, move.duration > 0 {
            move.animate(layout, completion: done)
        } else {
            UIView.animate(springDuration: 0.3, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: layout, completion: done)
        }
    }

    /// How long the keyboard is on its way, which iOS 18 says is half as long as it takes.
    private static let travel: TimeInterval = 0.5

    /// Keeps the rows as they are while the keyboard carries the chat. A batch landing on the way made the list drop the
    /// lines still sliding out over its top, leaving a blank there, and pushed the rest up a row in mid-move: in a busy
    /// chat, on nearly every opening.
    private func settleFoot(after seconds: TimeInterval) {
        if foot.settling == nil { foot.heldSince = CACurrentMediaTime() }
        foot.settling?.cancel()
        foot.settling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.footSettled()
        }
    }

    private func footSettled() {
        foot.settling = nil
        if let held = foot.heldRows {
            foot.heldRows = nil
            apply(held)
        }
        guard foot.returnsToNewest else { return }
        foot.returnsToNewest = false
        if isPaused, composer.isEditing { jumpToLatest() }
    }

    /// The rows to show now, or nil while they wait for the keyboard: whatever arrived meanwhile comes as one batch,
    /// after a second and a half at the latest, however often the keyboard goes up and down.
    func rowsToShow(_ next: ChatSnapshot) -> ChatSnapshot? {
        let joined = foot.heldRows.map(next.following) ?? next
        guard foot.settling == nil || CACurrentMediaTime() - foot.heldSince > 1.5 else {
            foot.heldRows = joined
            return nil
        }
        foot.heldRows = nil
        foot.heldSince = CACurrentMediaTime()
        return joined
    }

    /// Writing brings a chat being read back to its newest line, once the keyboard has stopped: scrolling there while
    /// the keyboard carries the chat left it blank between the two.
    func returnToNewest() {
        guard composerDock == .foot, foot.settling != nil else {
            jumpToLatest()
            return
        }
        foot.returnsToNewest = true
    }

    /// The room under the newest line while the composer rests at the foot: down to the screen's edge but for a little,
    /// or everything below the moderation bar's top when the bar, a pill standing on it, the tab bar or the keyboard of
    /// the chat beside this one is there.
    private var footResting: CGFloat {
        guard moderationBar.frame.height > 0 || pillRoom > 0 || barsOverFoot > 0 || keyboardAnchor?.isLifted == true else { return ChatMetrics.footRoom }
        return max(ChatMetrics.footRoom, view.bounds.maxY - moderationBar.frame.minY)
    }

    /// How much of the chat's foot lies under the tab bar or a stream that floats over it, up from the screen's edge; zero
    /// where only the home indicator is.
    private var barsOverFoot: CGFloat {
        let covered = view.safeAreaInsets.bottom
        return covered > (view.window?.safeAreaInsets.bottom ?? covered) + 1 ? covered : 0
    }

    /// Keeps the open composer above the tab bar when no keyboard lifts it there, as with a hardware one.
    func standOverBars() {
        composerOverBars?.constant = -barsOverFoot
    }

    @objc func voiceOverChanged() {
        guard composerDock == .foot, !composerOpen else { return }
        applyComposerPlacement(animated: false)
    }

    /// The list runs upside down, so its top inset is the chat's foot: room under the newest line for a pill that stays
    /// and, while the composer rests at the foot, everything from the moderation bar's top down when it shows, else a
    /// little room over the screen's bottom edge, where the beam glows. Its bottom inset keeps the oldest lines clear of the
    /// safe area over the chat's top. A list at its newest line stays there as the foot moves; one being read back
    /// keeps the line in view where it was while the list's bottom edge moves under it. A finger on the list, or a
    /// list still moving from one, is left alone. While the composer waits for the keyboard nothing moves at all: the
    /// pass that ends the wait does it, with the keyboard.
    func applyListInsets() {
        guard let collectionView, foot.wait == nil else { return }
        let resting = foot.isLaid ? footResting : 0
        let room = ChatMetrics.rowVertical + pillRoom + resting
        let far = view.safeAreaInsets.top
        let listBottom = collectionView.frame.maxY
        let moved = lastListBottom.map { listBottom - $0 } ?? 0
        lastListBottom = listBottom
        let current = collectionView.contentInset
        let atNewest = collectionView.contentOffset.y <= -current.top + 1
        if current.top != room || current.bottom != far {
            let insets = UIEdgeInsets(top: room, left: 0, bottom: far, right: 0)
            collectionView.contentInset = insets
            collectionView.verticalScrollIndicatorInsets = insets
        }
        let offset = collectionView.contentOffset.y
        if pullOpensComposer {
            pullOpensComposer = false
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: -room), animated: false)
            return
        }
        if settlesAtNewest, !collectionView.isTracking {
            settlesAtNewest = false
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: -room), animated: false)
            return
        }
        guard !collectionView.isTracking, !collectionView.isDecelerating else { return }
        if atNewest || !isPaused {
            if offset != -room { collectionView.contentOffset.y = -room }
        } else if abs(moved) > 0.5 {
            collectionView.contentOffset.y = max(-room, offset - moved)
        }
    }

    func scrollToLatest(animated: Bool) {
        guard collectionView.numberOfSections > 0, collectionView.numberOfItems(inSection: 0) > 0 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: animated)
    }

    @objc func chatTapped(_ tap: UITapGestureRecognizer) {
        let listWasMoving = tapFoundListMoving
        tapFoundListMoving = false
        guard !fingersAreForEmotes else { return }
        handleChatTap(at: tap.location(in: collectionView), listWasMoving: listWasMoving)
        DispatchQueue.main.async { [weak self] in self?.touchBeganAtFoot = nil }
    }

    /// A tap on the chat opens the composer resting at the foot, or else puts the keyboard away.
    @discardableResult
    func handleChatTap(at point: CGPoint, listWasMoving: Bool) -> Bool {
        guard opensComposer(at: point, listWasMoving: listWasMoving) else {
            foldComposerAhead()
            view.endEditing(true)
            return false
        }
        Haptics.impact(.soft)
        focusComposer()
        return true
    }

    /// Folds the composer as the keyboard is put away, so it goes down with the keyboard.
    func foldComposerAhead() {
        guard foldsIdleComposer, composerOpen, composer.isEditing else { return }
        composerOpen = false
        applyComposerPlacement(animated: true)
    }

    /// How far the list is pulled up past its newest line, which is the list's top since it runs upside down.
    private var pullPastNewest: CGFloat {
        -(collectionView.contentOffset.y + collectionView.adjustedContentInset.top)
    }

    /// Pulling the chat up past its newest line and letting go opens the composer, a way in anywhere on the chat that
    /// no name or emote is under. It counts only for a pull that began at the newest line with the composer at rest,
    /// so scrolling back down from reading never opens it.
    func beginPullToWrite() {
        pullArmed = false
        pullTicked = false
        pullOpensComposer = false
        pullHadTwoFingers = false
        pullBeganAtNewest = canCompose && placement == .foot && !isPaused && !searchShown && pullPastNewest > -1
        writeDragBeganAtNewest = composerIfLoaded?.isEditing == true && !isPaused && !searchShown && pullPastNewest > -1
        if pullBeganAtNewest { Haptics.prepareImpact(.soft) }
    }

    /// One soft tap under the finger the first time the pull is far enough to open the composer; going back and
    /// forth over the line in the same pull stays quiet.
    func trackPullToWrite() {
        guard pullBeganAtNewest, collectionView.isTracking else { return }
        notePullFingers()
        pullArmed = pullPastNewest >= ChatMetrics.pullToWrite
        guard pullArmed, !pullTicked else { return }
        pullTicked = true
        Haptics.impact(.soft)
    }

    func endPullToWrite() {
        pullOpensComposer = pullBeganAtNewest && pullArmed && placement == .foot
        pullBeganAtNewest = false
        pullArmed = false
    }

    /// Swiping the chat down to put the keyboard away drags the list back from its newest line, and the fold's inset
    /// pass leaves a list under a finger or still moving from one alone, so the chat stayed read back and the next pull
    /// up to write did nothing. A swipe that began at the newest line while writing settles back there instead: in the
    /// keyboard's own pass when the finger has already lifted, else as it lifts.
    func settleIfSwipedAway() {
        let swipe = collectionView.isTracking || collectionView.isDecelerating || CACurrentMediaTime() - writeDragEndedAt < 0.5
        guard writeDragBeganAtNewest, swipe, composerDock == .foot, foldsIdleComposer else { return }
        writeDragBeganAtNewest = false
        settlesAtNewest = true
        MidgarLog.info("chat settles at its newest line after the keyboard was swiped away", category: .chat)
    }

    /// Ends a drag: a settle waiting on the finger runs now on a short spring.
    func endWriteDrag() {
        writeDragEndedAt = CACurrentMediaTime()
        guard settlesAtNewest else { return }
        UIView.animate(springDuration: 0.3, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.applyListInsets()
        }
    }

    /// Opens the composer once the finger has left the list. The list's bounce back is stopped where it stands, so it
    /// holds there until the keyboard comes, and while the flag is up the next inset pass, inside the keyboard's own
    /// animation, takes the list on to its newest line even if UIKit still counts it as moving; the bounce used to win
    /// and leave the chat read back under the keyboard.
    func openComposerFromPull() {
        guard pullOpensComposer else { return }
        guard placement == .foot else {
            pullOpensComposer = false
            return
        }
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        MidgarLog.info("composer opened by pulling up\(pullOpensEmotes ? " with two fingers, on the emotes" : "")", category: .chat)
        focusComposer(emotes: pullOpensEmotes)
        if foot.wait == nil { pullOpensComposer = false }
    }

    /// While the composer rests at the foot a quick tap on a name or a reply line opens the composer like the rest of
    /// the chat, and a press and hold opens the author's card or the thread, so a thumb reaching for the chat never
    /// lands on a profile or a thread.
    @objc func targetHeld(_ hold: UILongPressGestureRecognizer) {
        guard hold.state == .began else { return }
        let point = hold.location(in: collectionView)
        guard let path = collectionView.indexPathForItem(at: point),
              let cell = collectionView.cellForItem(at: path) as? MessageCell,
              cell.holdTarget(at: cell.contentView.convert(point, from: collectionView)) else { return }
        Haptics.impact(.light)
    }

    /// A tap on the chat at its newest line opens the composer resting at the foot, unless it landed on something a
    /// message answers itself (a name, an emote, a link, a reply's thread), stopped a scroll, or came while the
    /// viewer reads back or searches.
    func opensComposer(at point: CGPoint, listWasMoving: Bool) -> Bool {
        guard placement == .foot, !listWasMoving, !isPaused, !searchShown, !searchField.isFirstResponder else { return false }
        if let path = collectionView.indexPathForItem(at: point),
           let cell = collectionView.cellForItem(at: path) as? MessageCell,
           cell.acts(at: cell.contentView.convert(point, from: collectionView)) {
            return false
        }
        return true
    }

    #if DEBUG
    /// Taps the chat where a thumb would, just above its newest line near the trailing edge, through the same path
    /// a finger takes, and says what the composer did.
    func tapChatForTesting() -> String {
        let line = view.convert(CGPoint(x: view.bounds.maxX - 24, y: moderationBar.frame.minY - 10), to: collectionView)
        let wasOpen = composerOpen
        let opened = handleChatTap(at: line, listWasMoving: collectionView.isDecelerating || collectionView.isDragging)
        if opened { return "opened" }
        return wasOpen ? "closed" : "stayed"
    }

    /// Lets go of the chat pulled well past its newest line, through the same path a finger takes, or two, and says what
    /// the composer did.
    func pullChatForTesting(fingers: Int = 1) -> String {
        beginPullToWrite()
        pullHadTwoFingers = fingers > 1
        collectionView.contentOffset.y = -collectionView.adjustedContentInset.top - ChatMetrics.pullToWrite - 20
        pullArmed = true
        endPullToWrite()
        openComposerFromPull()
        return composerOpen ? "opened" : "stayed"
    }

    /// Reads the chat back by some points, as a finger would, so the lines past the foot show their fade.
    func readBackForScreenshot(points: CGFloat) {
        isPaused = true
        viewModel.setPaused(true)
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.contentInset.top + points), animated: false)
    }

    /// Types into the search field of a chat that is read back.
    func searchForScreenshot(_ text: String) {
        searchField.text = text
        searchField.sendActions(for: .editingChanged)
    }
    #endif
}
