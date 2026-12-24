import UIKit
import MidgarCore
import MidgarUI

extension ChatViewController {
    /// What holds the bottom of the chat right now: the open composer, the safe area while the composer is folded
    /// elsewhere, or nothing at all while it rests at the foot and the list runs to the screen's edge.
    enum Placement {
        case docked
        case folded
        case foot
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
        case .tabAccessory: true
        case .foot: !UIAccessibility.isVoiceOverRunning
        }
    }

    var placement: Placement {
        guard canCompose, foldsIdleComposer, !composerOpen else { return .docked }
        return composerDock == .foot ? .foot : .folded
    }

    /// Folded, the composer gives the chat's bottom edge to the tab bar's accessory, or to the foot, where the list
    /// runs to the screen's edge with its newest line on the safe area's; open, the composer rides the keyboard and
    /// the chat ends at its top. The sign-in bar stays at the foot, the only way in to chat while signed out.
    func applyComposerPlacement(animated: Bool) {
        guard !isReadOnly else { return }
        if isAnonymous {
            let hidesBar = composerDock == .tabAccessory || hidesIdleComposer || beamRunsForCheck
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
            (foldedOverKeyboard, target == .folded),
            (barOnFoot, target == .foot),
            (listAboveBar, target != .foot),
            (listToScreenBottom, target == .foot),
            (composerKeyboardBottom, !waitsUnderKeyboard),
            (composerUnderKeyboard, waitsUnderKeyboard)
        ]
        for (constraint, active) in constraints where !active { constraint?.isActive = false }
        for (constraint, active) in constraints where active { constraint?.isActive = true }
        updateBeam()
    }

    /// At the foot the composer is carried by the keyboard: the chat's new bottom is set only once the keyboard says
    /// it is moving and laid out inside the keyboard's own animation, so the composer comes out from under the keyboard
    /// as it rises and goes back under it as it falls, never fading and never moving on its own. Nothing is laid out
    /// before then, so the composer cannot show at the screen's edge first. Without a keyboard to follow, as with a
    /// hardware one, it moves on a short spring of its own a main-queue turn later.
    private func awaitKeyboard() {
        guard !awaitsKeyboard else { return }
        awaitsKeyboard = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.awaitsKeyboard else { return }
            self.moveFoot(duration: 0, curve: nil)
        }
    }

    @objc func keyboardWillMove(_ notification: Notification) {
        guard awaitsKeyboard, let info = notification.userInfo else { return }
        let duration = (info[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0
        let curve = (info[UIResponder.keyboardAnimationCurveUserInfoKey] as? Int).map { UInt($0) }
        moveFoot(duration: duration, curve: curve)
    }

    private func moveFoot(duration: TimeInterval, curve: UInt?) {
        awaitsKeyboard = false
        placeComposer()
        let opens = placement == .docked
        if opens {
            composer.isHidden = false
            composer.alpha = 1
            composer.transform = .identity
        }
        let layout = {
            self.view.layoutIfNeeded()
            self.applyListInsets()
        }
        let done = { [weak self] (_: Bool) in
            guard let self, self.placement != .docked else { return }
            self.composer.isHidden = true
        }
        if duration > 0, let curve {
            UIView.animate(withDuration: duration, delay: 0, options: [UIView.AnimationOptions(rawValue: curve << 16), .beginFromCurrentState, .allowUserInteraction], animations: layout, completion: done)
        } else {
            UIView.animate(springDuration: 0.3, bounce: 0, initialSpringVelocity: 0, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: layout, completion: done)
        }
    }

    /// The room under the newest line while the composer rests at the foot: down to the screen's edge but for a little,
    /// or everything below the moderation bar's top when the bar, or a pill standing on it, is there.
    private var footResting: CGFloat {
        guard moderationBar.frame.height > 0 || pillRoom > 0 else { return ChatMetrics.footRoom }
        return max(ChatMetrics.footRoom, view.bounds.maxY - moderationBar.frame.minY)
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
    /// list still moving from one, is left alone.
    func applyListInsets() {
        guard let collectionView else { return }
        let resting = placement == .foot ? footResting : 0
        let foot = ChatMetrics.rowVertical + pillRoom + resting
        let far = view.safeAreaInsets.top
        let listBottom = collectionView.frame.maxY
        let moved = lastListBottom.map { listBottom - $0 } ?? 0
        lastListBottom = listBottom
        let current = collectionView.contentInset
        let atNewest = collectionView.contentOffset.y <= -current.top + 1
        if current.top != foot || current.bottom != far {
            let insets = UIEdgeInsets(top: foot, left: 0, bottom: far, right: 0)
            collectionView.contentInset = insets
            collectionView.verticalScrollIndicatorInsets = insets
        }
        let offset = collectionView.contentOffset.y
        if pullOpensComposer {
            pullOpensComposer = false
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: -foot), animated: false)
            return
        }
        if settlesAtNewest, !collectionView.isTracking {
            settlesAtNewest = false
            collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: -foot), animated: false)
            return
        }
        guard !collectionView.isTracking, !collectionView.isDecelerating else { return }
        if atNewest || !isPaused {
            if offset != -foot { collectionView.contentOffset.y = -foot }
        } else if abs(moved) > 0.5 {
            collectionView.contentOffset.y = max(-foot, offset - moved)
        }
    }

    @objc func chatTapped(_ tap: UITapGestureRecognizer) {
        let listWasMoving = tapFoundListMoving
        tapFoundListMoving = false
        handleChatTap(at: tap.location(in: collectionView), listWasMoving: listWasMoving)
    }

    /// A tap on the chat opens the composer resting at the foot, or else puts the keyboard away.
    @discardableResult
    func handleChatTap(at point: CGPoint, listWasMoving: Bool) -> Bool {
        guard opensComposer(at: point, listWasMoving: listWasMoving) else {
            foldComposerAhead()
            view.endEditing(true)
            return false
        }
        focusComposer()
        return true
    }

    /// Folds the composer as the keyboard is put away, so it goes down with the keyboard.
    func foldComposerAhead() {
        guard foldsIdleComposer, composerOpen, composer.isEditing else { return }
        composerOpen = false
        applyComposerPlacement(animated: true)
        onComposerSummaryChanged?()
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
        pullBeganAtNewest = canCompose && placement == .foot && !isPaused && !searchShown && pullPastNewest > -1
        writeDragBeganAtNewest = composerIfLoaded?.isEditing == true && !isPaused && !searchShown && pullPastNewest > -1
        if pullBeganAtNewest { Haptics.prepareImpact(.soft) }
    }

    /// One soft tap under the finger the first time the pull is far enough to open the composer; going back and
    /// forth over the line in the same pull stays quiet.
    func trackPullToWrite() {
        guard pullBeganAtNewest, collectionView.isTracking else { return }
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

    /// Opens the composer once the finger has left the list. The list's bounce back is stopped where it stands, and
    /// while the flag is up the next inset pass, inside the keyboard's own animation, sets the list at its newest line
    /// even if UIKit still counts it as moving; the bounce used to win and leave the chat read back under the keyboard.
    func openComposerFromPull() {
        guard pullOpensComposer else { return }
        guard placement == .foot else {
            pullOpensComposer = false
            return
        }
        collectionView.setContentOffset(collectionView.contentOffset, animated: false)
        MidgarLog.info("composer opened by pulling up", category: .chat)
        focusComposer()
        pullOpensComposer = false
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
