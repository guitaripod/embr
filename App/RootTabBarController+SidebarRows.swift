import EmbrCore
import UIKit

/// The rows of the system's sidebar: how each is drawn, its menu and its swipes.
extension RootTabBarController: UITabBarController.Sidebar.Delegate {
    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebarAvailabilityDidChange sidebar: UITabBarController.Sidebar
    ) {
        applyWindowShape(force: true)
        updateLiveRefresh()
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebarVisibilityWillChange sidebar: UITabBarController.Sidebar,
        animator: any UITabBarController.Sidebar.Animating
    ) {
        animator.addCompletion { [weak self] in
            self?.updateLiveRefresh()
            self?.showCounts()
        }
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        itemFor request: UITabSidebarItem.Request
    ) -> UITabSidebarItem {
        let item = UITabSidebarItem(request: request)
        styleSidebarItem(item)
        return item
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        update item: UITabSidebarItem
    ) {
        styleSidebarItem(item)
    }

    /// A live channel row: a round avatar, the category beneath the name, and a red dot with the
    /// viewer count at the trailing edge. The sidebar's other rows are a symbol, the channel's
    /// login and the chat's unread count, and the channel on screen wears a waveform.
    private func styleSidebarItem(_ item: UITabSidebarItem) {
        guard case .tab(let tab) = item.content else { return }
        if let entry = tab.userInfo as? LiveSidebarModel.Entry {
            var content = item.defaultContentConfiguration()
            content.imageProperties.maximumSize = CGSize(width: 28, height: 28)
            content.imageProperties.reservedLayoutSize = CGSize(width: 28, height: 28)
            content.imageProperties.cornerRadius = 14
            content.secondaryTextProperties.color = Theme.secondaryText
            content.secondaryTextProperties.numberOfLines = 1
            item.contentConfiguration = content
            item.accessories = [.customView(configuration: .init(
                customView: LiveViewerCountView(count: entry.stream.viewerCount),
                placement: .trailing(),
                reservedLayoutWidth: .actual,
                tintColor: Theme.secondaryText,
                maintainsFixedSize: false
            ))]
            return
        }
        guard let row = tab.userInfo as? SidebarModel.Row else { return }
        var content = item.defaultContentConfiguration()
        content.imageProperties.maximumSize = CGSize(width: 24, height: 24)
        content.imageProperties.reservedLayoutSize = CGSize(width: 24, height: 24)
        content.secondaryTextProperties.color = Theme.secondaryText
        content.secondaryTextProperties.numberOfLines = 1
        if row.alerts { content.textProperties.color = Theme.accent }
        item.contentConfiguration = content
        if row.badge == nil {
            item.accessories = []
        }
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        contextMenuConfigurationFor tab: UITab
    ) -> UIContextMenuConfiguration? {
        guard let host = selectedNavigationController?.topViewController else { return nil }
        if let entry = tab.userInfo as? LiveSidebarModel.Entry {
            let stream = entry.stream
            return ChannelActions.configuration(login: stream.userLogin, broadcasterID: stream.userID, name: stream.userName, from: host)
        }
        switch (tab.userInfo as? SidebarModel.Row)?.kind {
        case .channel(let id, let login, let name):
            return ChannelActions.configuration(login: login, broadcasterID: id, name: name, from: host)
        case .chat(let id, _, _):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
                UIMenu(children: [
                    UIAction(title: String(localized: "Close Chat"), image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in
                        ChatsModel.shared.close(id)
                    }
                ])
            }
        case nil:
            return nil
        }
    }

    /// Star or unstar a channel, close a chat, or forget a recently watched channel, from the row
    /// itself rather than from the page it opens.
    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        leadingSwipeActionsConfigurationFor tab: UITab
    ) -> UISwipeActionsConfiguration? {
        guard case .channel(let id, let login, let name)? = (tab.userInfo as? SidebarModel.Row)?.kind else { return nil }
        let isFavorite = FavoritesStore.shared.isFavorite(id)
        let action = UIContextualAction(
            style: .normal,
            title: isFavorite ? String(localized: "Unfavorite") : String(localized: "Favorite")
        ) { _, _, completion in
            FavoritesStore.shared.toggle(id: id, login: login, name: name)
            Haptics.notify(.success)
            completion(true)
        }
        action.image = UIImage(systemName: isFavorite ? "star.slash" : "star")
        action.backgroundColor = Theme.accent
        return UISwipeActionsConfiguration(actions: [action])
    }

    func tabBarController(
        _ tabBarController: UITabBarController,
        sidebar: UITabBarController.Sidebar,
        trailingSwipeActionsConfigurationFor tab: UITab
    ) -> UISwipeActionsConfiguration? {
        guard let row = tab.userInfo as? SidebarModel.Row else { return nil }
        switch row.kind {
        case .chat(let id, _, _):
            let close = UIContextualAction(style: .destructive, title: String(localized: "Close")) { _, _, completion in
                ChatsModel.shared.close(id)
                completion(true)
            }
            close.image = UIImage(systemName: "xmark")
            return UISwipeActionsConfiguration(actions: [close])
        case .channel(let id, _, _) where row.id.hasPrefix("recent."):
            let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove")) { _, _, completion in
                WatchHistoryStore.shared.remove(id: id)
                completion(true)
            }
            remove.image = UIImage(systemName: "clock.badge.xmark")
            return UISwipeActionsConfiguration(actions: [remove])
        case .channel:
            return nil
        }
    }
}
