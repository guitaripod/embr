import UIKit
import Combine
import EmbrCore

/// Polls the signed-in user's followed live channels on launch/foreground, badges
/// the Following tab with the live count, and hands each look to ``LiveAlertCenter``.
@MainActor
final class FollowedLiveService {
    static let shared = FollowedLiveService()

    let changes = PassthroughSubject<Void, Never>()
    private(set) var liveStreams: [LiveStream] = []

    private let auth: AuthControlling
    private let api: TwitchAPIProviding
    private weak var tabBar: RootTabBarController?
    private var refreshing = false
    private var generation = 0
    private var lastRefreshAt: Date?
    #if DEBUG
    private var replayedAlerts = false
    #endif
    private let minRefreshInterval: TimeInterval = 60

    init(auth: AuthControlling = AuthService.shared, api: TwitchAPIProviding = TwitchAPIClient.shared) {
        self.auth = auth
        self.api = api
    }

    func start(tabBar: RootTabBarController) {
        self.tabBar = tabBar
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshNow),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
        refreshForced()
    }

    @objc func refreshNow() {
        Task { await refresh(forced: false) }
    }

    func refreshForced() {
        Task { await refresh(forced: true) }
    }

    func reset() {
        generation &+= 1
        lastRefreshAt = nil
        liveStreams = []
        tabBar?.setFollowingBadge(0)
        changes.send()
    }

    private func refresh(forced: Bool) async {
        guard !refreshing else { return }
        if !forced, let last = lastRefreshAt, Date().timeIntervalSince(last) < minRefreshInterval { return }
        refreshing = true
        defer { refreshing = false }

        guard let user = await auth.currentUser() else {
            reset()
            return
        }
        let token = generation
        guard let page = try? await api.followedStreams(userID: user.id, after: nil, first: 100) else { return }
        guard token == generation else { return }
        let live = page.items
        tabBar?.setFollowingBadge(live.count)
        liveStreams = live
        changes.send()
        lastRefreshAt = Date()
        #if DEBUG
        if !replayedAlerts, ScreenshotRouter.option("LiveAlertReplay") == "1" {
            replayedAlerts = true
            LiveAlertCenter.shared.replayRecentForTesting()
        }
        #endif
        await LiveAlertCenter.shared.look(at: live)
    }
}
