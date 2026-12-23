import UIKit
import BackgroundTasks
import Combine
import UserNotifications
import EmbrCore
import MidgarCore

/// The viewer's live alerts: every look at the followed channels (in the app and in background refreshes) is compared
/// with the one before, what changed goes to the inbox, and what the viewer chose to hear about goes to the lock screen
/// with the channel's picture and the stream's, all in one stack, a crowd folded into one notification. A tap opens the
/// channel, or the inbox for a crowd; pressing and holding offers Watch and Stop Live Alerts.
@MainActor
final class LiveAlertCenter: NSObject {
    static let shared = LiveAlertCenter()
    static let refreshTaskID = "com.guitaripod.embr.livealerts"
    static let category = "embr.live"
    private static let watchAction = "embr.live.watch"
    private nonisolated static let stopAction = "embr.live.stop"
    private static let modeKey = "embr.liveAlerts.mode.v2"
    private static let choicesKey = "embr.liveAlerts.channels"
    private static let legacyModeKey = "embr.liveAlerts.mode"
    private static let legacyMutedKey = "embr.liveAlerts.muted"
    private static let ledgerKey = "embr.liveAlerts.ledger"
    private static let refreshInterval: TimeInterval = 15 * 60
    /// What Embr asks iOS for: banners and sound, and a link from iOS Settings to Embr's own Notifications page.
    static let authorizationOptions: UNAuthorizationOptions = [.alert, .sound, .providesAppNotificationSettings]

    let changes = PassthroughSubject<Void, Never>()
    private(set) var alerts: [LiveAlert] = []
    private(set) var unread: Set<String> = []
    private(set) var isLoaded = false

    private let database: DatabaseManager
    private let auth: AuthControlling
    private let api: TwitchAPIProviding
    private let defaults: UserDefaults
    private weak var root: RootTabBarController?
    private var pendingRoute: [AnyHashable: Any]?
    private var looking = false
    #if DEBUG
    private var isPosed = false
    private var replaying = false
    #endif

    init(
        database: DatabaseManager = .shared,
        auth: AuthControlling = AuthService.shared,
        api: TwitchAPIProviding = TwitchAPIClient.shared,
        defaults: UserDefaults = .standard
    ) {
        self.database = database
        self.auth = auth
        self.api = api
        self.defaults = defaults
        super.init()
        migrateLegacySettings()
    }

    var mode: LiveAlertMode {
        get { defaults.string(forKey: Self.modeKey).flatMap(LiveAlertMode.init(rawValue:)) ?? .picked }
        set {
            defaults.set(newValue.rawValue, forKey: Self.modeKey)
            MidgarLog.info("live alerts mode \(newValue.rawValue)", category: .app)
            scheduleRefresh()
            changes.send()
        }
    }

    /// What the viewer said for single channels: true to hear one go live, false to keep it quiet whatever the mode.
    var choices: [String: Bool] {
        (defaults.dictionary(forKey: Self.choicesKey) as? [String: Bool]) ?? [:]
    }

    var pickedCount: Int { choices.values.filter { $0 }.count }

    func isAlerting(_ channelID: String) -> Bool {
        LiveAlertPlan.hears(channelID, mode: mode, favorites: Set(FavoritesStore.shared.channels.map(\.id)), choices: choices)
    }

    /// Turns one channel's alerts on or off. Turning one on while alerts are off switches them back on for the picked
    /// channels, and asks iOS for permission the first time, so a single tap on a bell is all it takes.
    func setAlerting(_ channelID: String, _ isOn: Bool) {
        var next = choices
        next[channelID] = isOn
        defaults.set(next, forKey: Self.choicesKey)
        MidgarLog.info("live alerts \(isOn ? "on" : "off") for \(channelID)", category: .app)
        if isOn, mode == .off { mode = .picked }
        if isOn { requestAuthorizationIfUndecided() }
        changes.send()
    }

    private func requestAuthorizationIfUndecided() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard await center.notificationSettings().authorizationStatus == .notDetermined else { return }
            let granted = (try? await center.requestAuthorization(options: Self.authorizationOptions)) ?? false
            MidgarLog.info("live alerts authorization from a channel's bell granted=\(granted)", category: .app)
        }
    }

    /// Every channel used to alert unless muted; now every channel is quiet until picked. A viewer who had turned alerts
    /// off keeps them off, and the channels they had muted stay muted under any mode.
    private func migrateLegacySettings() {
        let legacyMode = defaults.string(forKey: Self.legacyModeKey)
        let legacyMuted = defaults.stringArray(forKey: Self.legacyMutedKey)
        guard legacyMode != nil || legacyMuted != nil else { return }
        if legacyMode == LiveAlertMode.off.rawValue, defaults.string(forKey: Self.modeKey) == nil {
            defaults.set(LiveAlertMode.off.rawValue, forKey: Self.modeKey)
        }
        if let legacyMuted, !legacyMuted.isEmpty {
            var next = choices
            for id in legacyMuted where next[id] == nil { next[id] = false }
            defaults.set(next, forKey: Self.choicesKey)
        }
        defaults.removeObject(forKey: Self.legacyModeKey)
        defaults.removeObject(forKey: Self.legacyMutedKey)
        MidgarLog.info("live alerts moved to picked channels (was \(legacyMode ?? "everyone"), \(legacyMuted?.count ?? 0) muted)", category: .app)
    }

    /// Hooks the notification center up and registers the background refresh; called before launch ends.
    func startAtLaunch() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let watch = UNNotificationAction(identifier: Self.watchAction, title: String(localized: "Watch", comment: "Live alert notification action"), options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "play.fill"))
        let stop = UNNotificationAction(identifier: Self.stopAction, title: String(localized: "Stop Live Alerts", comment: "Channel menu"), options: [.destructive], icon: UNNotificationActionIcon(systemImageName: "bell.slash"))
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [watch, stop], intentIdentifiers: ["INSendMessageIntent"])])
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskID, using: .main) { task in
            guard let task = task as? BGAppRefreshTask else { return }
            MainActor.assumeIsolated { LiveAlertCenter.shared.runBackgroundRefresh(task) }
        }
        Task { await load() }
        Task { await Self.offerSettingsLinkIfAuthorized() }
        NotificationCenter.default.addObserver(self, selector: #selector(didEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    /// Asks again with the same answer for a viewer who already allowed notifications, which adds the link to Embr's
    /// Notifications page under Embr in iOS Settings without showing anything.
    private static func offerSettingsLinkIfAuthorized() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional,
              settings.providesAppNotificationSettings == false else { return }
        _ = try? await center.requestAuthorization(options: authorizationOptions)
    }

    /// Embr's notification preferences, read as each notification is made.
    var preferences: NotificationPreferences {
        SettingsStore.shared.current.notificationPreferences
    }

    /// Makes a notification quiet in quiet hours (no sound, not lighting the screen) and silent when sound is off.
    func applyPreferences(to content: UNMutableNotificationContent, at date: Date = Date()) {
        let preferences = preferences
        content.sound = preferences.plays(at: date) ? .default : nil
        if preferences.isQuiet(at: date) { content.interruptionLevel = .passive }
    }

    func load() async {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        let stored = await database.liveAlerts()
        alerts = stored.map(\.alert)
        unread = Set(stored.filter { !$0.read }.map(\.alert.id))
        isLoaded = true
        changes.send()
    }

    /// Compares a look at the followed channels that are live with the last one and tells what changed.
    func look(at live: [LiveStream], now: Date = Date()) async {
        guard !looking else { return }
        looking = true
        defer { looking = false }
        if !FavoritesStore.shared.isLoaded { await FavoritesStore.shared.load() }
        let favorites = Set(FavoritesStore.shared.channels.map(\.id))
        let step = LiveAlertDiff.step(ledger: ledger, live: live, favorites: favorites, now: now)
        ledger = step.ledger
        let records = ActivityRadarCenter.shared.observe(live, now: now)
        if !records.isEmpty {
            MidgarLog.info("activity records: \(records.map(\.login).joined(separator: ", "))", category: .app)
            await add(records, now: now)
        }
        guard !step.alerts.isEmpty else { return }
        MidgarLog.info("live alerts: \(step.alerts.count) new (\(step.alerts.map(\.login).joined(separator: ", ")))", category: .app)
        await database.addLiveAlerts(step.alerts, now: now)
        await load()
        var planNow = now
        #if DEBUG
        if replaying {
            replaying = false
            planNow = step.alerts.map(\.startedAt).max() ?? now
        }
        #endif
        let notes = LiveAlertPlan.notes(for: step.alerts, mode: mode, favorites: favorites, choices: choices, preferences: preferences, now: planNow)
        await post(notes, favorites: favorites)
    }

    /// Puts what the radar found on the timeline, without a notification.
    func add(_ found: [LiveAlert], now: Date = Date()) async {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        await database.addLiveAlerts(found, now: now)
        await load()
    }

    func markAllRead() {
        guard !unread.isEmpty else { return }
        unread = []
        changes.send()
        Task { await database.markLiveAlertsRead() }
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func delete(_ ids: [String]) {
        alerts.removeAll { ids.contains($0.id) }
        unread.subtract(ids)
        changes.send()
        Task { await database.deleteLiveAlerts(ids: ids) }
    }

    /// Signing out forgets the inbox, the ledger and the picked channels, which belong to the account's follows.
    func reset() {
        alerts = []
        unread = []
        defaults.removeObject(forKey: Self.ledgerKey)
        defaults.removeObject(forKey: Self.choicesKey)
        ActivityRadarCenter.shared.reset()
        WhisperCenter.shared.reset()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID)
        changes.send()
    }

    /// The main window's tabs are ready to take a tapped notification.
    func rootReady(_ root: RootTabBarController) {
        self.root = root
        guard let route = pendingRoute else { return }
        pendingRoute = nil
        open(route)
    }

    private var ledger: LiveAlertLedger {
        get {
            guard let data = defaults.data(forKey: Self.ledgerKey) else { return LiveAlertLedger() }
            return (try? JSONDecoder().decode(LiveAlertLedger.self, from: data)) ?? LiveAlertLedger()
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.ledgerKey)
        }
    }

    @objc private func didEnterBackground() {
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        guard mode != .off else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskID)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.refreshInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            MidgarLog.debug("live alerts refresh not scheduled: \(error)", category: .app)
        }
    }

    private func runBackgroundRefresh(_ task: BGAppRefreshTask) {
        scheduleRefresh()
        let work = Task { @MainActor in
            defer { task.setTaskCompleted(success: !Task.isCancelled) }
            guard self.mode != .off, let user = await self.auth.currentUser() else { return }
            guard let page = try? await self.api.followedStreams(userID: user.id, after: nil, first: 100) else { return }
            await self.look(at: page.items)
            MidgarLog.info("live alerts background look: \(page.items.count) live", category: .app)
            await ActivityRadarCenter.shared.sweepIfDue()
        }
        task.expirationHandler = { work.cancel() }
    }

    /// Sends the notes with the first one last, so it lies on top of the stack.
    private func post(_ notes: [LiveAlertPlan.Note], favorites: Set<String>) async {
        guard !notes.isEmpty else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let faces = await NoticeAvatar.pictures(of: Self.pictured(notes), api: api)
        for note in notes.reversed() {
            let request: UNNotificationRequest
            switch note {
            case .single(let alert):
                request = UNNotificationRequest(identifier: alert.id, content: await content(for: alert, avatar: faces[alert.channelID], favorite: favorites.contains(alert.channelID)), trigger: nil)
            case .digest(let crowd):
                request = UNNotificationRequest(identifier: "digest-\(crowd.map(\.id).joined().hashValue)", content: digest(crowd, faces: crowd.compactMap { faces[$0.channelID] }), trigger: nil)
            }
            do {
                try await center.add(request)
            } catch {
                MidgarLog.notice("live alert not posted: \(error)", category: .app)
            }
        }
    }

    /// The channels whose pictures the notes show: each single's, and the first four of a crowd.
    private static func pictured(_ notes: [LiveAlertPlan.Note]) -> [String] {
        notes.flatMap { note in
            switch note {
            case .single(let alert): [alert.channelID]
            case .digest(let crowd): crowd.prefix(4).map(\.channelID)
            }
        }
    }

    /// "FINAL FANTASY X · 1.2K viewers", or whichever of the two is known.
    static func subtitle(for alert: LiveAlert) -> String {
        var parts = alert.gameName.isEmpty ? [] : [alert.gameName]
        if alert.viewerCount > 0 { parts.append(String(localized: "\(ViewerFormat.string(alert.viewerCount)) viewers")) }
        return parts.joined(separator: " · ")
    }

    private func content(for alert: LiveAlert, avatar: UIImage?, favorite: Bool) async -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        switch alert.kind {
        case .live:
            content.title = String(localized: "\(alert.displayName) is live", comment: "Live alert notification title")
            content.subtitle = Self.subtitle(for: alert)
            content.body = alert.title.isEmpty ? String(localized: "Streaming now", comment: "Live alert notification body without a title") : alert.title
        case .category:
            content.title = String(localized: "\(alert.displayName) switched to \(alert.gameName)", comment: "Live alert notification title when a favorite changes category")
            content.body = alert.title
        case .record, .video, .clip, .emotes, .release:
            content.title = alert.displayName
            content.body = alert.title
        }
        applyPreferences(to: content)
        content.threadIdentifier = NoticeAvatar.liveThread
        content.categoryIdentifier = Self.category
        content.relevanceScore = favorite ? 1 : 0.5
        content.targetContentIdentifier = alert.login
        content.userInfo = ["channelID": alert.channelID, "login": alert.login, "name": alert.displayName]
        let stream = preferences.streamPicture ? await picture(of: alert) : nil
        return NoticeAvatar.dress(content, senderID: alert.channelID, avatar: avatar, stream: stream)
    }

    private func digest(_ crowd: [LiveAlert], faces: [UIImage]) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(crowd.count) channels you follow went live", comment: "Live alert notification title for several channels at once")
        content.body = Self.names(crowd.map(\.displayName))
        applyPreferences(to: content)
        content.threadIdentifier = NoticeAvatar.liveThread
        content.relevanceScore = 0.4
        content.userInfo = ["inbox": true]
        return NoticeAvatar.dress(content, senderID: "crowd", avatar: NoticeAvatar.crowd(faces), stream: nil)
    }

    /// "lumenfox, nightjar, kitebright and 4 more".
    static func names(_ names: [String], shown: Int = 3) -> String {
        guard names.count > shown else { return ListFormatter.localizedString(byJoining: names) }
        let more = names.count - shown
        return ListFormatter.localizedString(byJoining: Array(names.prefix(shown)) + [String(localized: "\(more) more", comment: "The end of a list of channels, as in “and 4 more”")])
    }

    /// The stream's picture as it is now, which the notification shows when it is long-pressed or expanded.
    private func picture(of alert: LiveAlert) async -> UIImage? {
        guard let url = alert.thumbnailURL(width: 1280, height: 720) else { return nil }
        return await ImageLoader.shared.image(for: url, targetScale: 1)
    }

    /// Stops a channel's alerts from its notification and clears the ones still showing.
    private func stopFromNotification(_ channelID: String) async {
        setAlerting(channelID, false)
        let center = UNUserNotificationCenter.current()
        let shown = await center.deliveredNotifications().map(\.request)
            .filter { $0.content.userInfo["channelID"] as? String == channelID }
            .map(\.identifier)
        center.removeDeliveredNotifications(withIdentifiers: shown)
    }

    private func open(_ info: [AnyHashable: Any]) {
        guard let root else {
            pendingRoute = info
            return
        }
        if info["settings"] as? String == "notifications" {
            openNotificationSettings()
            return
        }
        root.presentedViewController?.dismiss(animated: false)
        if let partnerID = info["whisper"] as? String {
            MidgarLog.info("whisper notification opens the conversation", category: .app)
            openActivity(root).openWhisper(partnerID: partnerID)
        } else if let id = info["channelID"] as? String, let login = info["login"] as? String {
            MidgarLog.info("live alert opens \(login)", category: .app)
            root.openChannel(id: id, login: login, name: info["name"] as? String ?? login)
        } else {
            MidgarLog.info("live alert opens the inbox", category: .app)
            openActivity(root)
        }
    }

    /// Settings › Notifications, as a tab or opened over the tabs; waits for the window when iOS Settings launched Embr.
    func openNotificationSettings() {
        guard let root else {
            pendingRoute = ["settings": "notifications"]
            return
        }
        MidgarLog.info("notification settings opened from iOS Settings", category: .app)
        root.presentedViewController?.dismiss(animated: false)
        if root.settingsIsTab { root.select(.settings) } else { root.presentSettings() }
        root.settingsNavigationController.popToRootViewController(animated: false)
        (root.settingsNavigationController.viewControllers.first as? SettingsViewController)?.showNotifications(animated: false)
    }

    @discardableResult
    private func openActivity(_ root: RootTabBarController) -> LiveAlertsViewController {
        root.select(.following)
        root.selectedNavigationController?.popToRootViewController(animated: false)
        let page = LiveAlertsViewController()
        root.selectedNavigationController?.pushViewController(page, animated: true)
        return page
    }

    #if DEBUG
    /// Forgets the two followed streams that started last, so the next look announces them again as if they had just
    /// begun: a way to see real alerts and notifications arrive on a device without waiting for someone to go live.
    func replayRecentForTesting(now: Date = Date()) {
        var next = ledger
        guard next.takenAt != nil else { return }
        let recent = FollowedLiveService.shared.liveStreams.sorted { $0.startedAt > $1.startedAt }.prefix(2)
        for stream in recent { next.live[stream.userID] = nil }
        next.takenAt = recent.map(\.startedAt).min()
        ledger = next
        replaying = true
        MidgarLog.info("live alerts replay: \(recent.count) recent stream(s) forgotten", category: .app)
    }

    /// Sends real notifications for these streams, one by one or as a crowd, whatever the viewer picked.
    func notifyForTesting(_ live: [LiveStream], crowd: Bool) async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: Self.authorizationOptions)
        let alerts = LiveAlertDiff.step(ledger: LiveAlertLedger(takenAt: .distantPast), live: live, favorites: [], now: Date()).alerts
        await post(alerts.prefix(3).map(LiveAlertPlan.Note.single) + (crowd ? [.digest(Array(alerts.dropFirst(3)))] : []), favorites: [])
        MidgarLog.info("test notifications posted: \(alerts.count), senders \(NoticeAvatar.showsSenders)", category: .app)
    }

    /// Fills the inbox in memory for a screenshot, from the demo's live channels.
    private(set) var posedLive: [LiveStream] = []

    func poseForScreenshot(_ posed: [LiveAlert], unread: Int, live: [LiveStream]) {
        isPosed = true
        posedLive = live
        alerts = posed
        self.unread = Set(posed.prefix(unread).map(\.id))
        isLoaded = true
        changes.send()
    }
    #endif
}

extension LiveAlertCenter: UNUserNotificationCenterDelegate {
    /// iOS Settings' link under Embr's notifications opens Embr's own Notifications page.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, openSettingsFor notification: UNNotification?) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { LiveAlertCenter.shared.openNotificationSettings() }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// The completion handler form, called back on the main queue: the async form finished on a background thread,
    /// where UIKit's snapshot update after a tapped notification aborts the app (`_performBlockAfterCATransactionCommitSynchronizes`).
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        nonisolated(unsafe) let done = completionHandler
        guard response.actionIdentifier != UNNotificationDismissActionIdentifier else {
            DispatchQueue.main.async { done() }
            return
        }
        nonisolated(unsafe) let route = Self.route(from: response.notification.request.content.userInfo)
        let stops = response.actionIdentifier == Self.stopAction
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if stops, let channelID = route["channelID"] as? String {
                    Task {
                        await LiveAlertCenter.shared.stopFromNotification(channelID)
                        done()
                    }
                } else {
                    LiveAlertCenter.shared.open(route)
                    done()
                }
            }
        }
    }

    private nonisolated static func route(from info: [AnyHashable: Any]) -> [AnyHashable: Any] {
        Dictionary(uniqueKeysWithValues: info.compactMap { key, value -> (AnyHashable, Any)? in
            switch value {
            case let text as String: (key, text)
            case let flag as Bool: (key, flag)
            default: nil
            }
        })
    }
}
