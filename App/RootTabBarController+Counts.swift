import UIKit

/// The live and unread counts the rooms carry, and where each shape of window shows them.
extension RootTabBarController {
    /// Whether the rooms stand in the bar along an iPad's top, rather than in its sidebar or along the window's foot.
    private var showsTopBar: Bool {
        traitCollection.userInterfaceIdiom == .pad && traitCollection.horizontalSizeClass == .regular && (!usesSidebar || sidebar.isHidden)
    }

    /// Writes each room's count where this window shows it in Embr's colors: a badge in the accent on the bar along a
    /// phone's edge, a plain count on the sidebar's row, and after the room's name in the bar along an iPad's top, which
    /// draws every badge in the system's alarm red whatever color it is given. A count that comes while a page slides in
    /// or out finds its place when the page has arrived.
    func showCounts() {
        let inTitle = showsTopBar
        var moved = false
        for room in [Tab.following, .favorites, .chats] {
            guard let tab = uiTab(for: room) else { continue }
            let count = counts[room].flatMap { $0 > 0 ? "\($0)" : nil }
            let name = EmbrSidebarOutline.title(of: room)
            let title = inTitle ? [name, count].compactMap { $0 }.joined(separator: " ") : name
            let badge = inTitle ? nil : count
            if tab.title != title { tab.title = title }
            guard tab.badgeValue != badge else { continue }
            tab.badgeValue = badge
            moved = true
        }
        tabBar.items?.forEach { item in
            let color = roomLook?.accent ?? NoticePalette.count
            guard item.badgeColor != color else { return }
            item.badgeColor = color
            item.setBadgeTextAttributes([.foregroundColor: roomLook?.onAccent ?? NoticePalette.onCount], for: .normal)
        }
        if moved, selectedNavigationController?.transitionCoordinator == nil { layOutColumn() }
    }

    func setCount(_ count: Int, for room: Tab) {
        guard counts[room] != count else { return }
        counts[room] = count
        showCounts()
    }
}
