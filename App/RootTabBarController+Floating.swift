import UIKit

/// What the tab bar takes up in its window as it is drawn.
private struct TabBarBody {
    let frame: CGRect
    let radius: CGFloat
    /// Whether it runs from edge to edge, as before Liquid Glass.
    let isFlush: Bool
}

/// The stream that goes on playing on the tab bar after its page is gone.
extension RootTabBarController {
    private static let floatingGap: CGFloat = 10
    private static let floatingWidth: CGFloat = 420
    /// What the strip of open chats and the page's bar take of the Chats room before its first line.
    private static let chatsHead: CGFloat = 100

    func setUpFloatingPlayer() {
        addChild(floatingPlayer)
        view.addSubview(floatingPlayer.view)
        floatingPlayer.hang(in: view)
        floatingPlayer.didMove(toParent: self)
        floatingPlayer.onExpand = { [weak self] in self?.openFloatingChannel() }
        floatingPlayer.onArrive = { [weak self] in self?.dockFloatingPlayer() }
        floatingPlayer.onCover = { [weak self] in
            self?.applyFloatingInset()
            self?.selectedViewController?.view.layoutIfNeeded()
        }
    }

    /// The player stands behind the tab bar, so the bar's buttons stay in front of the glass they share; anywhere else it
    /// lies over everything.
    func dockFloatingPlayer() {
        let bar = tabBarBody
        floatingPlayer.stand(on: bar.map(dock(on:)) ?? dockByItself())
        if bar != nil, let front = view.subviews.first(where: { tabBar.isDescendant(of: $0) }) {
            view.insertSubview(floatingPlayer.view, belowSubview: front)
        } else {
            view.bringSubviewToFront(floatingPlayer.view)
        }
        applyFloatingInset()
    }

    /// Lifts every room's foot over the player, so a list's last row and a chat's newest line come clear of it. Beside
    /// chats it lifts them wherever it stands, since their message fields are at the foot.
    private func applyFloatingInset() {
        let onBar = tabBarBody != nil, covers = floatingPlayer.covers
        for room in roomStacks {
            let besideChats = !onBar && room === chatsNav && !coversTabBar
            let gap = besideChats && covers > 0 ? Self.floatingGap * 2 : 0
            let inset = onBar || besideChats ? covers + gap : 0
            if room.additionalSafeAreaInsets.bottom != inset { room.additionalSafeAreaInsets.bottom = inset }
        }
    }

    /// The bar across the bottom of the window as it is drawn: the glass that holds the rooms, together with a composer
    /// folded into it, or before Liquid Glass the whole bar. A phone on its side keeps an empty place for a button beside
    /// the rooms, which is no part of it. Nil where the rooms stand elsewhere or are away.
    private var tabBarBody: TabBarBody? {
        guard !VerticalBar.isPresent(in: traitCollection), !tabBar.isHidden, tabBar.alpha > 0, !coversTabBar, tabBar.isDescendant(of: view) else { return nil }
        let bar = tabBar.convert(tabBar.bounds, to: view)
        guard bar.width > view.bounds.width / 2, bar.minY > view.bounds.height / 2, bar.minY < view.bounds.height - 1 else { return nil }
        guard #available(iOS 26.0, *) else { return TabBarBody(frame: bar, radius: 22, isFlush: true) }
        let pieces = tabBar.subviews.filter { piece in
            piece.bounds.height >= 40 && piece.bounds.width < tabBar.bounds.width && !piece.isHidden && piece.subviews.contains { !$0.isHidden }
        }
        guard let first = pieces.first else { return nil }
        let glass = pieces.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        var frame = tabBar.convert(glass, to: view)
        if let composer = bottomAccessory?.contentView, composer.window != nil {
            frame = frame.union(composer.convert(composer.bounds, to: view))
        }
        return TabBarBody(frame: frame, radius: glass.height / 2, isFlush: false)
    }

    private func dock(on bar: TabBarBody) -> FloatingPlayerDock {
        FloatingPlayerDock(
            left: bar.frame.minX, right: view.bounds.width - bar.frame.maxX, bottom: view.bounds.height - bar.frame.maxY,
            width: bar.frame.width, base: bar.frame.height, radius: bar.radius, isFlush: bar.isFlush,
            room: bar.frame.minY - view.safeAreaInsets.top - (selectedRoom == .chats ? Self.chatsHead : 0)
        )
    }

    private func dockByItself() -> FloatingPlayerDock {
        let safe = view.safeAreaInsets
        let width = min(Self.floatingWidth, view.bounds.width - safe.left - safe.right - Self.floatingGap * 2)
        let right = safe.right + Self.floatingGap, bottom = safe.bottom + Self.floatingGap
        return FloatingPlayerDock(
            left: view.bounds.width - right - width, right: right, bottom: bottom, width: width, radius: 28,
            room: view.bounds.height - bottom - safe.top, allowsOpen: (!isTabBarHidden || roomsReturn) && !coversTabBar && selectedRoom != .chats
        )
    }

    private var coversTabBar: Bool {
        selectedNavigationController?.viewControllers.contains(where: \.hidesBottomBarWhenPushed) == true
    }
}
