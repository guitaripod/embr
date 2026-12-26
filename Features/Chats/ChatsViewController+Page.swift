import EmbrCore
import MidgarCore
import UIKit

/// A picture of a chat that has just left the front, and on which side of it the next one's capsule lies.
struct LeavingChat {
    let picture: UIView
    let next: String
    let side: CGFloat
}

/// The tab as one page. The chat in front decides how all of it looks: the page runs behind the bars and the capsules to
/// every edge of the screen, and the bars and the capsules take their colors from it. Beside one
/// another on an iPad each chat keeps its own page in its column, and the tab wears the one picked last.
extension ChatsViewController {
    func setUpPage() {
        view.backgroundColor = Theme.background
        page.frame = view.bounds
        page.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page)
        if #unavailable(iOS 26.0) {
            let clear = UINavigationBarAppearance()
            clear.configureWithTransparentBackground()
            navigationItem.standardAppearance = clear
            navigationItem.scrollEdgeAppearance = clear
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self, SupporterThemeTrait.self]) { (controller: ChatsViewController, _) in
            controller.repaintStrip(animated: controller.isDressed && controller.isOnScreen)
        }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        switch page.style?.isDark {
        case true?: .lightContent
        case false?: .darkContent
        case nil: .default
        }
    }

    /// The style the tab wears: that of the chat in front, or of the one picked last where several stand side by side.
    var pageStyle: ChatStyle? {
        guard let front = model.selected?.id else { return nil }
        return styles.style(for: front)
    }

    /// Whether one chat has the tab to itself, so its messages lie on the tab's own page.
    private var standsAlone: Bool { shown.count <= 1 }

    /// Puts the page, the bars and everything on them in the style of the chat in front, poured from where it was
    /// picked.
    func dressPage() {
        columnViews.values.forEach { $0.setStandsOnPage(standsAlone) }
        edge.isHidden = !standsAlone || shown.isEmpty
        let next = pageStyle
        let animated = isDressed && isOnScreen
        isDressed = !shown.isEmpty || isDressed
        let origin = pourOrigin ?? model.selected.flatMap { middle(of: .chat($0.id)) }
        pourOrigin = nil
        let changed = next != page.style
        let pours = page.show(next, from: origin, over: leaving?.picture, animated: animated)
        if let leaving, leaving.picture.superview == nil { slideAway(leaving) }
        edge.show(next, animated: animated && pours)
        if changed {
            overrideUserInterfaceStyle = next?.interfaceStyle ?? .unspecified
            MidgarLog.info("chats page wears \(next?.template ?? (next == nil ? "nothing" : "a style of its own"))", category: .ui)
        }
        if changed || !animated { dressBars(animated: animated, withPour: pours) }
        updateStrip(animated: animated)
        if let leaving { arrive(after: leaving, inPour: pours) }
        leaving = nil
    }

    /// Lays the strip of page that messages melt under at the chat's top edge.
    func layOutPage() {
        edge.lie(at: CGRect(x: 0, y: columns.frame.minY, width: view.bounds.width, height: ChatsEdgeView.height), over: page.frame)
        layOutCapsules()
    }

    private var pageInk: ChatStyle.Ink {
        page.style?.middle ?? ChatStyle.Ink(Theme.background, traits: traitCollection)
    }

    private var pageText: ChatStyle.Ink {
        page.style?.readableText ?? (pageInk.luminance < 0.4 ? .white : .black)
    }

    private var isPageDark: Bool { pageInk.luminance < 0.4 }

    /// The bars belong to the whole app, so they wear the page's look only while this tab is in front. When the page pours,
    /// each turns as it is reached.
    func dressBars(animated: Bool, withPour pours: Bool = false) {
        guard isOnScreen else { return }
        barTurns.forEach { $0.cancel() }
        let style = page.style
        let accent = style?.pageAccent(on: pageInk)
        let look = style.map { style in
            RoomLook(appearance: style.interfaceStyle, accent: accent?.uiColor, onAccent: accent.map { $0.prefersDarkText ? .black : .white })
        }
        let top = { [weak self] in
            guard let self else { return }
            self.navigationController?.navigationBar.overrideUserInterfaceStyle = look?.appearance ?? .unspecified
            self.navigationController?.navigationBar.tintColor = look?.accent ?? Theme.accent
            self.navigationController?.setNeedsStatusBarAppearanceUpdate()
        }
        let foot = { [weak self] in
            guard let self else { return }
            (self.tabBarController as? RootTabBarController)?.wear(look)
        }
        guard animated else {
            barTurns = []
            top()
            foot()
            return
        }
        let waits = pours && !Motion.reduced
        barTurns = [(waits ? ChatsPageView.reachesTop : 0, top), (waits ? ChatsPageView.reachesFoot : 0, foot)].map { delay, turn in
            let item = DispatchWorkItem { UIView.animate(withDuration: 0.25, delay: 0, options: .allowUserInteraction, animations: turn) }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    func undressBars() {
        barTurns.forEach { $0.cancel() }
        barTurns = []
        navigationController?.navigationBar.overrideUserInterfaceStyle = .unspecified
        navigationController?.navigationBar.tintColor = Theme.accent
        (tabBarController as? RootTabBarController)?.wear(nil)
    }

    /// Brings other chats to the front. Where one chat takes the place of another only a picture of the one that leaves
    /// is taken here, and the next is built once the way is under way (`arrive`): building a chat takes an iPhone XS
    /// several frames, which the viewer would otherwise wait after the tap.
    func changeChats(to next: [String], in order: [String]) {
        let before = shown
        if isOnScreen, !Motion.reduced, before.count == 1, next.count == 1, let old = before.first, let new = next.first,
           columnViews[old] != nil, let from = order.firstIndex(of: old), let to = order.firstIndex(of: new),
           let picture = view.resizableSnapshotView(from: columns.frame, afterScreenUpdates: false, withCapInsets: .zero) {
            picture.frame = columns.frame
            leaving = LeavingChat(picture: picture, next: new, side: to > from ? 1 : -1)
            columnViews[old]?.alpha = 0
            shown = next
            return
        }
        shown = next
        layoutColumns()
    }

    /// Builds the chat that comes to the front, after the frame that starts the way to it has gone to the screen.
    private func arrive(after leaving: LeavingChat, inPour pours: Bool) {
        isArriving = true
        CATransaction.flush()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isArriving else { return }
            self.layoutColumns()
            self.finishArrival()
            guard self.shown == [leaving.next], let arriving = self.columnViews[leaving.next] else { return }
            if pours {
                self.page.bring(arriving)
            } else {
                self.slideIn(arriving, from: leaving.side)
            }
        }
    }

    /// Between two chats on the same page there is nothing to pour, so the one before leaves away from the picked capsule
    /// and the new one slides in from its side.
    private func slideAway(_ leaving: LeavingChat) {
        let picture = leaving.picture
        view.insertSubview(picture, aboveSubview: page)
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseIn, .allowUserInteraction]) {
            picture.alpha = 0
            picture.transform = CGAffineTransform(translationX: -24 * leaving.side, y: 0)
        } completion: { _ in picture.removeFromSuperview() }
    }

    private func slideIn(_ arriving: UIView, from side: CGFloat) {
        arriving.alpha = 0
        arriving.transform = CGAffineTransform(translationX: 40 * side, y: 0)
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.88, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            arriving.alpha = 1
            arriving.transform = .identity
        }
    }
}

/// The capsules over the chats.
extension ChatsViewController {
    func chip(for item: StripItem) -> ChatChip {
        let fallback = ChatStyle.Ink(Theme.accent, traits: traitCollection)
        switch item {
        case .mentions:
            let unseen = model.unseenMentions
            let paint = (page.style ?? .plain).capsulePaint(page: pageInk, text: pageText, fallback: fallback)
            return ChatChip(
                title: String(localized: "Mentions"), showsTitle: !standsInBarRow, symbol: "at", count: unseen, alert: unseen > 0,
                paint: paint, isDark: isPageDark
            )
        case .add:
            let paint = (page.style ?? .plain).capsulePaint(page: pageInk, text: pageText, fallback: fallback)
            return ChatChip(title: String(localized: "Add a Chat"), showsTitle: false, symbol: "plus", paint: paint, isDark: isPageDark)
        case .chat(let id):
            let session = model.session(for: id)
            let style = styles.style(for: id)
            return ChatChip(
                title: model.entries.first { $0.id == id }?.name ?? id,
                count: session?.unread ?? 0,
                alert: (session?.highlights ?? 0) > 0,
                isSelected: shown.contains(id),
                avatar: avatars[id],
                isLive: liveIDs.contains(id),
                isStyled: style?.accent != nil,
                capsule: style?.capsule ?? .plain,
                paint: (style ?? .plain).capsulePaint(page: pageInk, text: pageText, fallback: fallback),
                isDark: isPageDark
            )
        }
    }

    /// Busy chats change the model several times a second; the strip is applied again only when its capsules or their
    /// order changed, and then only those that look different are redrawn.
    func updateStrip(animated: Bool) {
        let items: [StripItem] = [.mentions] + model.entries.map { .chat($0.id) } + [.add]
        let states = Dictionary(uniqueKeysWithValues: items.map { ($0, chip(for: $0)) })
        let before = chipStates
        let current = stripSource.snapshot()
        let changed = items.filter { before[$0] != nil && before[$0] != states[$0] }
        chipStates = states
        defer { layOutCapsules() }
        guard current.itemIdentifiers == items else {
            var snapshot = NSDiffableDataSourceSnapshot<Int, StripItem>()
            snapshot.appendSections([0])
            snapshot.appendItems(items, toSection: 0)
            snapshot.reconfigureItems(changed.filter { current.indexOfItem($0) != nil })
            stripSource.apply(snapshot, animatingDifferences: false)
            return
        }
        for item in changed {
            guard let state = states[item], let cell = cell(for: item) else { continue }
            cell.show(state, animated: animated)
        }
        let resized = changed.filter { before[$0]?.widthKey != states[$0]?.widthKey }
        guard !resized.isEmpty else { return }
        var snapshot = current
        snapshot.reconfigureItems(resized)
        stripSource.apply(snapshot, animatingDifferences: false)
    }

    /// Gives every capsule its colors again, as when the app's own page changes under them.
    func repaintStrip(animated: Bool) {
        guard isViewLoaded, strip != nil, stripSource != nil else { return }
        updateStrip(animated: animated)
    }

    private func cell(for item: StripItem) -> ChatChipCell? {
        stripSource.indexPath(for: item).flatMap { strip.cellForItem(at: $0) } as? ChatChipCell
    }

    func isDrawnByStage(_ item: StripItem) -> Bool {
        capsules.isPlaying && (chipStates[item]?.capsule.effect ?? .none) != .none
    }

    /// Tells the stage where every capsule with an effect lies. The strip measures its capsules as they come on screen,
    /// so it is asked again after each layout.
    func layOutCapsules() {
        guard strip != nil, stripSource != nil else { return }
        let layout = strip.collectionViewLayout
        let figures = stripSource.snapshot().itemIdentifiers.enumerated().compactMap { index, item -> ChatCapsuleFigure? in
            guard let chip = chipStates[item], chip.capsule.effect != .none,
                  let frame = layout.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame else { return nil }
            return chip.figure(id: item.stageID, frame: frame, isPressed: item == pressedItem)
        }
        capsules.show(figures, row: CGSize(width: max(layout.collectionViewContentSize.width, strip.bounds.width), height: strip.bounds.height))
        handCapsulesToStage()
    }

    /// Lets the capsules with an effect be drawn by the stage once it plays, and by their cells whenever it does not.
    func handCapsulesToStage() {
        for item in stripSource.snapshot().itemIdentifiers { cell(for: item)?.setDrawnByStage(isDrawnByStage(item)) }
    }

    func press(_ item: StripItem?) {
        guard pressedItem != item else { return }
        pressedItem = item
        layOutCapsules()
    }

    /// The middle of a capsule on the page, nil while it is out of sight.
    func middle(of item: StripItem) -> CGPoint? {
        cell(for: item).map { page.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), from: $0) }
    }
}
