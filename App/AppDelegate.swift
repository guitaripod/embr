import UIKit
import EmbrCore
import MidgarCore
import MidgarKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    private let didFirstRunKey = "didFirstRun"

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationCoordinator.mask
    }

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        EmbrMidgar.configureLogging()
        #if DEBUG
        DemoWorld.resetLaunchState()
        MidgarFrameWatch.shared.startIfRequested()
        #endif
        performFirstRunIfNeeded()
        _ = AppContainer.shared
        EmbrMidgar.shared.start()
        MidgarHeroRenderer.prepare()
        ClipModeTransition.prepare()
        HearthRenderer.prepare()
        ChatBeamRenderer.prepare()
        ChatCapsuleRenderer.prepare()
        ReviewPrompt.start()
        NetworkMonitor.shared.start()
        RemoteConfigService.shared.start()
        SupporterStore.shared.start()
        StudioProStore.shared.start()
        FavoritesSync.shared.start()
        LibrarySync.shared.start()
        LiveAlertCenter.shared.startAtLaunch()
        WhisperCenter.shared.startAtLaunch()
        MidgarLog.info("app launched", category: .app)
        return true
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let activity = options.userActivities.first { $0.activityType == StreamWindow.activityType }
            ?? connectingSceneSession.stateRestorationActivity
        if StreamWindow.channel(from: activity) != nil {
            let configuration = UISceneConfiguration(name: "Stream Window", sessionRole: connectingSceneSession.role)
            configuration.delegateClass = StreamSceneDelegate.self
            return configuration
        }
        let configuration = UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main else { return }
        KeyCommands.build(into: builder)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        KeyCommands.canPerform(action) ?? super.canPerformAction(action, withSender: sender)
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        KeyCommands.validate(command)
    }

    private func performFirstRunIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: didFirstRunKey) else { return }
        KeychainTokenStore.shared.clearSync()
        defaults.set(true, forKey: didFirstRunKey)
        MidgarLog.info("first run: wiped stale credentials", category: .app)
    }
}
