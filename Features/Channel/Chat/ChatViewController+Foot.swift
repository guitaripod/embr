import UIKit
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
    /// The composer's move is committed before the keyboard is asked for, so its spring is already running while
    /// UIKit takes an older iPhone some 40 ms of main thread to bring the keyboard.
    func focusComposer(emotes: Bool = false) {
        guard canCompose else {
            if isAnonymous { delegate?.chatViewControllerDidRequestLogin(self) }
            return
        }
        if foldsIdleComposer, !composerOpen {
            composerOpen = true
            applyComposerPlacement(animated: true)
            CATransaction.flush()
        }
        if emotes {
            composer.beginWithEmotes()
        } else {
            _ = composer.becomeFirstResponder()
        }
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
            let hidesBar = composerDock == .tabAccessory || hidesIdleComposer
            guestBar.isHidden = hidesBar
            dockedBottom?.isActive = !hidesBar
            foldedBottom?.isActive = hidesBar
            return
        }
        let target = placement
        let constraints: [(NSLayoutConstraint?, Bool)] = [
            (dockedBottom, target == .docked),
            (foldedBottom, target == .folded),
            (barOnFoot, target == .foot),
            (listAboveBar, target != .foot),
            (listToScreenBottom, target == .foot)
        ]
        for (constraint, active) in constraints where !active { constraint?.isActive = false }
        for (constraint, active) in constraints where active { constraint?.isActive = true }
        footFade.isHidden = composerDock != .foot
        updateFootBlur()
        let opens = target == .docked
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

    /// The band past the safe area's bottom edge where lines read back blur and fade away while the composer rests at
    /// the foot; never less than a finger's width of fade on a screen with no home indicator.
    func setUpFootFade() {
        footFade.translatesAutoresizingMaskIntoConstraints = false
        footFade.isHidden = true
        view.insertSubview(footFade, aboveSubview: collectionView)
        let onSafeArea = footFade.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        onSafeArea.priority = .defaultHigh
        NSLayoutConstraint.activate([
            footFade.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footFade.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footFade.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footFade.heightAnchor.constraint(greaterThanOrEqualToConstant: ChatMetrics.footFadeMinimum),
            onSafeArea
        ])
    }

    @objc func voiceOverChanged() {
        guard composerDock == .foot, !composerOpen else { return }
        applyComposerPlacement(animated: false)
    }

    /// Keeps the newest line clear of the look pill.
    func applyPillRoom() {
        pillRoom = lookTastePill.reservesRoom ? lookTastePill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height + ChatMetrics.edge : 0
        applyListInsets()
    }

    /// The list runs upside down, so its top inset is the chat's foot: room under the newest line for the look pill
    /// and, while the composer rests at the foot, everything from the safe area's edge (or the moderation bar on it)
    /// down to the screen's, where lines read back fade away. Its bottom inset keeps the oldest lines clear of the
    /// safe area over the chat's top. A list at its newest line stays there as the foot moves; one being read back
    /// keeps the line in view where it was while the list's bottom edge moves under it. A finger on the list, or a
    /// list still moving from one, is left alone.
    func applyListInsets() {
        guard let collectionView else { return }
        defer { updateFootBlur() }
        let resting = placement == .foot ? max(0, view.bounds.maxY - moderationBar.frame.minY) : 0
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
        guard !collectionView.isTracking, !collectionView.isDecelerating else { return }
        if atNewest || !isPaused {
            if offset != -foot { collectionView.contentOffset.y = -foot }
        } else if abs(moved) > 0.5 {
            collectionView.contentOffset.y = max(-foot, offset - moved)
        }
    }

    /// The foot's blur shows only as far as lines have slid under it: at rest the band is the page's own colour and
    /// cannot be seen, and reading back frosts each line as it goes.
    func updateFootBlur() {
        guard let collectionView, placement == .foot, !footFade.isHidden, footFade.bounds.height > 0 else {
            footFade.blurAmount = 0
            return
        }
        let inset = collectionView.contentInset.top
        let fromNewest = collectionView.contentOffset.y + inset
        let newestEdge = collectionView.frame.maxY - inset + fromNewest
        footFade.blurAmount = (newestEdge - footFade.frame.minY) / footFade.bounds.height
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

    /// Folds the composer before the keyboard is put away, as `focusComposer` opens it before asking for one.
    func foldComposerAhead() {
        guard foldsIdleComposer, composerOpen, composer.isEditing else { return }
        composerOpen = false
        applyComposerPlacement(animated: true)
        onComposerSummaryChanged?()
        CATransaction.flush()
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
    #endif
}
