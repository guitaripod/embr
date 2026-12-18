import UIKit
import Combine
import EmbrCore
import MidgarCore

/// A channel in a window of its own on iPad, beside Embr's main window in Split View or Stage Manager, so two streams
/// play side by side: chosen from a channel's menu, or by dragging a stream to the edge of the screen. The window holds
/// only the channel page, plays its own stream and stops it when closed; it never hands its player to the main
/// window's floating bar.
@MainActor
enum StreamWindow {
    static let activityType = "com.guitaripod.embr.stream"

    /// Windows of their own exist where the system offers more than one, which is iPad (and a Mac).
    static var isAvailable: Bool {
        UIApplication.shared.supportsMultipleScenes && UIDevice.current.userInterfaceIdiom == .pad
    }

    static func activity(id: String, login: String, name: String) -> NSUserActivity {
        let activity = NSUserActivity(activityType: activityType)
        activity.title = name
        activity.userInfo = ["id": id, "login": login, "name": name]
        activity.targetContentIdentifier = "stream:\(login)"
        return activity
    }

    /// The channel a stream window's activity names, or nil for any other activity.
    static func channel(from activity: NSUserActivity?) -> ChannelInfo? {
        guard let activity, activity.activityType == activityType,
              let id = activity.userInfo?["id"] as? String, !id.isEmpty,
              let login = activity.userInfo?["login"] as? String, !login.isEmpty else { return nil }
        let name = activity.userInfo?["name"] as? String ?? login
        return ChannelInfo(
            id: id,
            broadcasterLogin: login,
            broadcasterName: name.isEmpty ? login : name,
            gameID: "",
            gameName: "",
            title: "",
            language: "",
            tags: [],
            isLive: true
        )
    }

    static func open(id: String, login: String, name: String, from scene: UIWindowScene?) {
        var request = UISceneSessionActivationRequest(role: .windowApplication, userActivity: activity(id: id, login: login, name: name))
        let options = UIScene.ActivationRequestOptions()
        options.requestingScene = scene
        request.options = options
        UIApplication.shared.activateSceneSession(for: request) { error in
            MidgarLog.info("stream window for \(login) failed: \(error.localizedDescription)", category: .ui)
        }
        MidgarLog.info("stream window opened for \(login)", category: .ui)
    }

    static func openAction(id: String, login: String, name: String, from vc: UIViewController?) -> UIAction? {
        guard isAvailable else { return nil }
        return UIAction(title: String(localized: "Open in New Window"), image: UIImage(systemName: "macwindow.badge.plus")) { [weak vc] _ in
            Haptics.selection()
            open(id: id, login: login, name: name, from: vc?.view.window?.windowScene)
        }
    }

    /// Whether a view sits in a stream window rather than the main one.
    static func contains(_ view: UIView?) -> Bool {
        view?.window?.windowScene?.delegate is StreamSceneDelegate
    }

    /// Closes the stream window a view sits in.
    static func close(_ view: UIView?) {
        guard let scene = view?.window?.windowScene, scene.delegate is StreamSceneDelegate else { return }
        UIApplication.shared.requestSceneSessionDestruction(scene.session, options: nil)
    }
}

/// The scene of a stream window: the channel page alone in a navigation stack, dressed like the main window, restored
/// with its channel when Embr launches again, and its stream stopped when the window closes.
final class StreamSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var activity: NSUserActivity?
    private var page: ChannelViewController?
    private var themeObservation: AnyCancellable?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let activity = connectionOptions.userActivities.first { $0.activityType == StreamWindow.activityType }
            ?? session.stateRestorationActivity
        guard let channel = StreamWindow.channel(from: activity) else {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil)
            return
        }
        self.activity = activity
        let window = SceneDelegate.dressedWindow(for: windowScene)
        let page = ChannelViewController(channel: channel)
        window.rootViewController = UINavigationController(rootViewController: page)
        self.window = window
        self.page = page
        windowScene.title = channel.broadcasterName
        window.makeKeyAndVisible()
        themeObservation = SceneDelegate.followTheme(window)
        MidgarLog.info("stream window connected for \(channel.broadcasterLogin)", category: .app)
    }

    func stateRestorationActivity(for scene: UIScene) -> NSUserActivity? {
        activity
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        page?.windowClosed()
        page = nil
        window = nil
    }
}
