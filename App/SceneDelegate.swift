import UIKit
import Combine
import EmbrCore
import MidgarBoardUI
import MidgarCore
import MidgarUI

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    private let completedOnboardingKey = "completedOnboarding"
    private let router = DeepLinkRouter()
    private var root: RootTabBarController?
    private var cancellables = Set<AnyCancellable>()

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let window = Self.dressedWindow(for: windowScene)

        let tabBar = RootTabBarController()
        self.root = tabBar
        window.rootViewController = tabBar
        self.window = window
        window.makeKeyAndVisible()
        LiveAlertCenter.shared.rootReady(tabBar)

        Self.followTheme(window).store(in: &cancellables)

        #if DEBUG
        if ScreenshotRouter.option("Orientation") == "landscape" {
            ScreenshotRouter.requestLandscape(from: tabBar, after: OrientationCoordinator.isPhone ? 3.5 : 0)
        }
        if ScreenshotRouter.handle(tabBar, deepLinks: router) {
            MidgarLog.info("scene connected (screenshot route)", category: .app)
            return
        }
        #endif

        let pending = connectionOptions.urlContexts.map(\.url) + connectionOptions.userActivities.compactMap(Self.webPage)
        if !presentOnboardingIfNeeded(over: tabBar, then: pending) {
            handle(pending)
        }
        MidgarBugBoard.handle(connectionOptions)
        MidgarLog.info("scene connected", category: .app)
    }

    /// Returns the app to its first-run state after the user deleted their account: back to the
    /// first tab with every pushed page closed, then onboarding over it. The stores were already
    /// emptied by ``AppDataEraser``, which also cleared the onboarding flag.
    func restartToFirstRun() {
        guard let root else { return }
        root.dismiss(animated: false)
        root.tabs.forEach { ($0.viewController as? UINavigationController)?.popToRootViewController(animated: false) }
        if let first = root.tabs.first {
            root.selectedTab = first
            root.layOutColumn()
        }
        window?.overrideUserInterfaceStyle = Self.interfaceStyle(for: SettingsStore.shared.current.theme)
        presentOnboardingIfNeeded(over: root, then: [])
    }

    /// A window in Embr's colors, accent and theme, for the main window and every stream window.
    static func dressedWindow(for scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        window.tintColor = Theme.accent
        window.traitOverrides[SupporterThemeTrait.self] = SupporterStore.shared.theme
        window.backgroundColor = Theme.background
        window.overrideUserInterfaceStyle = interfaceStyle(for: SettingsStore.shared.current.theme)
        return window
    }

    /// Keeps a window light, dark or with the system as the viewer's setting changes.
    static func followTheme(_ window: UIWindow) -> AnyCancellable {
        SettingsStore.shared.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak window] settings in
                window?.overrideUserInterfaceStyle = SceneDelegate.interfaceStyle(for: settings.theme)
            }
    }

    private static func interfaceStyle(for theme: Settings.ThemePreference) -> UIUserInterfaceStyle {
        switch theme {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        handle(URLContexts.map(\.url))
    }

    /// The one quick action on the app's Home Screen icon opens the bug board.
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(MidgarBugBoard.handle(shortcutItem))
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        SettingsStore.shared.flush()
    }

    /// Moves the window to the display the device has just changed to, before it paints the layout of
    /// the display it left, and dissolves the picture it was showing out over the new layout.
    @available(iOS 26.0, *)
    func windowScene(
        _ windowScene: UIWindowScene,
        didUpdateEffectiveGeometry previousEffectiveGeometry: UIWindowScene.Geometry
    ) {
        guard !windowScene.effectiveGeometry.isInteractivelyResizing else { return }
        MidgarDisplayMove.perform(in: window)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        Self.webPage(userActivity).map(route)
    }

    /// The web page a link outside Embr stood for, which arrives in the launch itself when Embr was not running.
    private static func webPage(_ activity: NSUserActivity) -> URL? {
        activity.activityType == NSUserActivityTypeBrowsingWeb ? activity.webpageURL : nil
    }

    private func handle(_ links: [URL]) {
        links.forEach(route)
    }

    private func route(_ url: URL) {
        guard let root else { return }
        Task { await router.handle(url, from: root) }
    }

    private func offerLiveAlertsIfSignedIn(from presenter: UIViewController?) {
        guard let presenter else { return }
        Task {
            guard await AuthService.shared.currentUser() != nil else { return }
            LiveAlertsPrompt.offerAfterSignIn(from: presenter)
        }
    }

    @discardableResult
    private func presentOnboardingIfNeeded(over presenter: UIViewController, then pending: [URL]) -> Bool {
        guard !UserDefaults.standard.bool(forKey: completedOnboardingKey) else { return false }
        let onboarding = OnboardingViewController { [weak self, weak presenter] in
            UserDefaults.standard.set(true, forKey: self?.completedOnboardingKey ?? "completedOnboarding")
            presenter?.dismiss(animated: true) {
                self?.handle(pending)
                self?.offerLiveAlertsIfSignedIn(from: presenter)
            }
        }
        onboarding.modalPresentationStyle = .fullScreen
        onboarding.isModalInPresentation = true
        presenter.present(onboarding, animated: false)
        return true
    }

}
