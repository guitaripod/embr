import EmbrCore
import UIKit

@MainActor
enum ChannelActions {
    static func menu(login: String, broadcasterID: String, name: String, from vc: UIViewController, extraActions: [UIAction] = []) -> UIMenu {
        let window = vc is ChannelViewController ? nil : StreamWindow.openAction(id: broadcasterID, login: login, name: name, from: vc)
        return UIMenu(children: [window].compactMap { $0 } + [
            favoriteAction(login: login, broadcasterID: broadcasterID, name: name),
            alertsAction(broadcasterID: broadcasterID),
            openInChatsAction(login: login, broadcasterID: broadcasterID, name: name, from: vc),
            UIAction(title: String(localized: "View Profile"), image: UIImage(systemName: "person.crop.circle")) { [weak vc] _ in
                guard let vc else { return }
                let profile = ProfileSheetViewController(login: login, navigator: vc.navigationController)
                SheetShape.prepare(profile, from: vc)
                vc.present(profile, animated: true)
            },
            UIAction(title: String(localized: "Videos & Clips"), image: UIImage(systemName: "film.stack")) { [weak vc] _ in
                vc?.navigationController?.pushViewController(
                    ChannelVideosViewController(broadcasterID: broadcasterID, channelName: name),
                    animated: true
                )
            },
            ShareSheet.action(.channel(id: broadcasterID, login: login, name: name), from: vc)
        ] + extraActions)
    }

    /// Every channel is quiet until the viewer picks it; this turns one channel's live alerts on or off from any menu
    /// it appears in. A quiet channel still shows in Activity.
    private static func alertsAction(broadcasterID: String) -> UIAction {
        let alerting = LiveAlertCenter.shared.isAlerting(broadcasterID)
        return UIAction(
            title: alerting ? String(localized: "Stop Live Alerts", comment: "Channel menu") : String(localized: "Notify Me When Live", comment: "Channel menu"),
            image: UIImage(systemName: alerting ? "bell.slash" : "bell.badge")
        ) { _ in
            LiveAlertCenter.shared.setAlerting(broadcasterID, !alerting)
            Haptics.selection()
        }
    }

    static func configuration(
        login: String,
        broadcasterID: String,
        name: String,
        from vc: UIViewController,
        extraActions: [UIAction] = []
    ) -> UIContextMenuConfiguration {
        UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak vc] _ in
            guard let vc else { return nil }
            return menu(login: login, broadcasterID: broadcasterID, name: name, from: vc, extraActions: extraActions)
        }
    }

    /// A channel dragged out of a list carries the link Share sends, so on iPad it drops into Messages, Notes or Safari as
    /// the channel's page, and dropped at the edge of the screen it opens in a window of its own beside Embr.
    static func dragItems(id: String, login: String, name: String) -> [UIDragItem] {
        let provider = NSItemProvider(object: SharedLink.channel(login.lowercased()).url() as NSURL)
        provider.suggestedName = name
        if StreamWindow.isAvailable, !id.isEmpty {
            provider.registerObject(StreamWindow.activity(id: id, login: login, name: name), visibility: .all)
        }
        let item = UIDragItem(itemProvider: provider)
        item.localObject = login
        return [item]
    }

    /// Keeps the channel's chat open in the Chats tab and goes there.
    private static func openInChatsAction(login: String, broadcasterID: String, name: String, from vc: UIViewController) -> UIAction {
        UIAction(title: String(localized: "Open in Chats"), image: UIImage(systemName: "bubble.left.and.bubble.right")) { [weak vc] _ in
            ChatsModel.shared.open(ChatsModel.Entry(id: broadcasterID, login: login, name: name))
            Haptics.selection()
            let root = (vc as? RootTabBarController) ?? (vc?.tabBarController as? RootTabBarController)
            root?.select(.chats)
        }
    }

    private static func favoriteAction(login: String, broadcasterID: String, name: String) -> UIAction {
        let favorites = FavoritesStore.shared
        let isFavorite = favorites.isFavorite(broadcasterID)
        return UIAction(
            title: isFavorite ? String(localized: "Remove from Favorites") : String(localized: "Add to Favorites"),
            image: UIImage(systemName: isFavorite ? "star.slash" : "star"),
            attributes: isFavorite ? .destructive : []
        ) { _ in
            favorites.toggle(id: broadcasterID, login: login, name: name)
            Haptics.notify(.success)
        }
    }
}
