import UIKit
import EmbrCore
import MidgarCore

final class DeepLinkRouter {
    let api: TwitchAPIProviding

    @MainActor
    init(api: TwitchAPIProviding = AppContainer.shared.api) {
        self.api = api
    }

    @MainActor
    func handle(_ url: URL, from root: RootTabBarController) async {
        if isFavoritesLink(url) {
            MidgarLog.info("deep link opens Favorites", category: .app)
            root.presentedViewController?.dismiss(animated: false)
            root.select(.favorites)
            return
        }
        if isLibraryLink(url) {
            MidgarLog.info("deep link opens the Library", category: .app)
            root.presentedViewController?.dismiss(animated: false)
            root.select(.library)
            return
        }
        if isStudioLink(url) {
            MidgarLog.info("deep link opens the Studio sample stream", category: .app)
            guard let covering = root.presentedViewController else {
                StudioLauncher.openSample(from: root)
                return
            }
            covering.dismiss(animated: false) { StudioLauncher.openSample(from: root) }
            return
        }
        guard let link = SharedLink(url) else {
            MidgarLog.debug("ignored deep link \(url.host ?? "") \(url.path)", category: .app)
            return
        }
        MidgarLog.info("deep link opens \(link.path)", category: .app)
        await open(link, saying: SharedLine.lines(in: url), from: root)
    }

    @MainActor
    func open(login: String, saying lines: [SharedLine] = [], from root: RootTabBarController) async {
        do {
            guard let user = try await api.user(login: login),
                  let channel = try await api.channelInfo(broadcasterID: user.id) else {
                presentNotFound(login: login, from: root)
                return
            }
            let page = ChannelViewController(channel: channel)
            push(page, from: root)
            SharedNoteView.show(lines, on: .channel(id: channel.id, login: login, name: channel.broadcasterName, artwork: user.profileImageURL), over: page)
        } catch {
            MidgarLog.notice("deep link resolution failed for \(login): \(error)", category: .app)
            presentNotFound(login: login, from: root)
        }
    }

    @MainActor
    func push(_ destination: UIViewController, from root: RootTabBarController) {
        guard let navigation = navigationStack(in: root) else {
            root.present(destination, animated: true)
            return
        }
        navigation.pushViewController(destination, animated: true)
    }

    @MainActor
    private func navigationStack(in root: RootTabBarController) -> UINavigationController? {
        if let navigation = root.selectedViewController as? UINavigationController {
            return navigation
        }
        return root.selectedViewController?.navigationController
    }

    /// `embr://favorites`, the destination of the App Store in-app event that announces the tab.
    private func isFavoritesLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "embr" && url.host?.lowercased() == "favorites"
    }

    /// `embr://library`: the saved clips, the videos kept to watch later and the ones to continue.
    private func isLibraryLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "embr" && url.host?.lowercased() == "library"
    }

    /// `embr://studio`, the destination of the App Store in-app event that announces Embr Studio: the sample stream,
    /// which needs no account and no live channel.
    private func isStudioLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "embr" && url.host?.lowercased() == "studio"
    }

    @MainActor
    private func presentNotFound(login: String, from root: RootTabBarController) {
        let alert = UIAlertController(
            title: String(localized: "Channel Not Found"),
            message: String(localized: "Could not open \"\(login)\"."),
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        let presenter = root.presentedViewController ?? root
        presenter.present(alert, animated: true)
    }
}
