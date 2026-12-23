import Foundation
import Combine
import UserNotifications
import EmbrCore
import MidgarCore

/// Everything the viewer's channels do between streams, gathered for Activity from free sources: schedules and
/// cancellations, highlights and uploads, clips taking off and record audiences from Helix, new emotes from Twitch,
/// 7TV, BTTV and FFZ, games coming out from IGDB, and Twitch's own status page. It sweeps the favorites and the
/// channels watched lately every two hours at most; news goes to the Activity timeline without a notification.
@MainActor
final class ActivityRadarCenter {
    static let shared = ActivityRadarCenter()
    static let sweepInterval: TimeInterval = 2 * 3_600
    static let releaseInterval: TimeInterval = 20 * 3_600
    static let statusInterval: TimeInterval = 10 * 60
    static let watchLimit = 40
    private static let firstLook: TimeInterval = 48 * 3_600

    /// What the radar remembers between launches.
    nonisolated struct State: Codable, Sendable, Equatable {
        var lastSweep: Date?
        var lastReleaseCheck: Date?
        var emotes: [String: [String]] = [:]
        var book = ActivityRadar.AudienceBook()
        var tally = ActivityRadar.GameTally()
        var upcoming: [ActivityRadar.Upcoming] = []
        var releases: [ActivityRadar.Release] = []
        var reminders: [String: Date] = [:]
    }

    let changes = PassthroughSubject<Void, Never>()
    private(set) var state: State
    private(set) var status: ActivityRadar.TwitchStatus?
    private(set) var isSweeping = false

    private let api: TwitchAPIClient
    private let database: DatabaseManager
    private let auth: AuthControlling
    private let file: URL
    private var statusAt: Date?
    #if DEBUG
    private var isPosed = false
    #endif

    init(api: TwitchAPIClient = .shared, database: DatabaseManager = .shared, auth: AuthControlling = AuthService.shared, file: URL? = nil) {
        self.api = api
        self.database = database
        self.auth = auth
        self.file = file ?? Self.defaultFile
        state = (try? Data(contentsOf: self.file)).flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    private static var defaultFile: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("activity-radar.json")
    }

    /// The next streams and releases, soonest first, without the ones already over.
    func comingUp(now: Date = Date()) -> [ComingUp] {
        let live = Set(FollowedLiveService.shared.liveStreams.map(\.userID))
        let streams = state.upcoming
            .filter { !live.contains($0.channel.id) && ($0.end ?? $0.start.addingTimeInterval(3_600)) > now && $0.start > now.addingTimeInterval(-15 * 60) }
            .map { ComingUp.stream($0) }
        let games = state.releases.filter { $0.date > now }.map { ComingUp.release($0) }
        return (streams + games).sorted { $0.date < $1.date }
    }

    func hasReminder(_ id: String) -> Bool { state.reminders[id] != nil }

    /// True in a DEBUG demo capture, which must not sweep or record real channels; release builds have no demo.
    private static var isDemo: Bool {
        #if DEBUG
        DemoWorld.isActive
        #else
        false
        #endif
    }

    /// Notes what a look at the followed channels saw: the games they play, and audiences bigger than Embr has seen
    /// them draw, which come back as timeline items.
    func observe(_ live: [LiveStream], now: Date = Date()) -> [LiveAlert] {
        guard !Self.isDemo else { return [] }
        state.tally.note(live, now: now)
        let result = ActivityRadar.records(book: state.book, streams: live, now: now)
        state.book = result.book
        save()
        return result.alerts
    }

    /// Runs a sweep when the last one is two hours old, or now when `force` is set.
    func sweepIfDue(force: Bool = false, now: Date = Date()) async {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        guard !isSweeping, !Self.isDemo else { return }
        if !force, let last = state.lastSweep, now.timeIntervalSince(last) < Self.sweepInterval { return }
        isSweeping = true
        changes.send()
        defer {
            isSweeping = false
            changes.send()
        }
        let started = Date()
        let channels = await watchSet()
        let since = state.lastSweep ?? now.addingTimeInterval(-Self.firstLook)
        let favorites = Set(FavoritesStore.shared.channels.map(\.id))
        let findings = await withTaskGroup(of: Finding.self) { group -> [Finding] in
            var results: [Finding] = []
            var pending = channels.makeIterator()
            for _ in 0..<6 {
                guard let channel = pending.next() else { break }
                group.addTask { await Self.look(at: channel, since: since, emotes: favorites.contains(channel.id), api: self.api, now: now) }
            }
            while let finding = await group.next() {
                results.append(finding)
                if let channel = pending.next() {
                    group.addTask { await Self.look(at: channel, since: since, emotes: favorites.contains(channel.id), api: self.api, now: now) }
                }
            }
            return results
        }
        var alerts: [LiveAlert] = []
        var schedules: [(channel: ActivityChannel, segments: [ScheduleSegment])] = []
        for finding in findings {
            alerts += ActivityRadar.newVideos(finding.videos, channel: finding.channel, since: since)
            if let clip = ActivityRadar.risingClip(finding.clips, channel: finding.channel, now: now) { alerts.append(clip) }
            if let emoteAlert = noteEmotes(finding) { alerts.append(emoteAlert) }
            if let segments = finding.segments { schedules.append((finding.channel, segments)) }
        }
        let live = Set(FollowedLiveService.shared.liveStreams.map(\.userID))
        let looked = Set(schedules.map(\.channel.id))
        state.upcoming = ActivityRadar.upcoming(schedules, live: live, now: now) + state.upcoming.filter { !looked.contains($0.channel.id) && $0.start > now }
        state.upcoming.sort { $0.start < $1.start }
        alerts += await checkReleases(now: now)
        state.lastSweep = now
        pruneReminders(now: now)
        save()
        if !alerts.isEmpty { await LiveAlertCenter.shared.add(alerts, now: now) }
        MidgarLog.info("activity sweep: \(channels.count) channels, \(alerts.count) new (\(Dictionary(grouping: alerts, by: \.kind.rawValue).mapValues(\.count))), \(state.upcoming.count) coming up, \(Int(Date().timeIntervalSince(started) * 1000)) ms", category: .app)
    }

    /// Twitch's status, at most every ten minutes.
    func refreshStatus(now: Date = Date()) async {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        if let statusAt, now.timeIntervalSince(statusAt) < Self.statusInterval { return }
        statusAt = now
        do {
            status = try await api.twitchStatus()
            MidgarLog.info("twitch status: \(status?.isTroubled == true ? "troubled \(status?.troubled.map(\.name) ?? [])" : "operational")", category: .app)
            changes.send()
        } catch {
            MidgarLog.notice("twitch status not read: \(error)", category: .app)
        }
    }

    /// Asks for a notification when a scheduled stream starts, or takes the ask back.
    func toggleReminder(_ upcoming: ActivityRadar.Upcoming) async -> Bool {
        let id = "reminder-\(upcoming.id)"
        let center = UNUserNotificationCenter.current()
        if state.reminders[upcoming.id] != nil {
            state.reminders[upcoming.id] = nil
            center.removePendingNotificationRequests(withIdentifiers: [id])
            save()
            changes.send()
            return false
        }
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: LiveAlertCenter.authorizationOptions)
        }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "\(upcoming.channel.name) is going live", comment: "Reminder notification title when a scheduled stream starts")
        content.body = upcoming.title.isEmpty ? upcoming.category : upcoming.title
        LiveAlertCenter.shared.applyPreferences(to: content, at: upcoming.start)
        content.threadIdentifier = NoticeAvatar.liveThread
        content.categoryIdentifier = LiveAlertCenter.category
        content.relevanceScore = 1
        content.userInfo = ["channelID": upcoming.channel.id, "login": upcoming.channel.login, "name": upcoming.channel.name]
        let avatar = await NoticeAvatar.pictures(of: [upcoming.channel.id], api: AppContainer.shared.api)[upcoming.channel.id]
        let dressed = NoticeAvatar.dress(content, senderID: upcoming.channel.id, avatar: avatar, stream: nil)
        let wait = max(5, upcoming.start.timeIntervalSinceNow)
        let request = UNNotificationRequest(identifier: id, content: dressed, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
        do {
            try await center.add(request)
            state.reminders[upcoming.id] = upcoming.start
            save()
            changes.send()
            MidgarLog.info("reminder set for \(upcoming.channel.login) in \(Int(wait / 60)) min", category: .app)
            return true
        } catch {
            MidgarLog.notice("reminder not set: \(error)", category: .app)
            return false
        }
    }

    /// Signing out forgets what belongs to the account's channels.
    func reset() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: state.reminders.keys.map { "reminder-\($0)" })
        state = State()
        status = nil
        statusAt = nil
        save()
        changes.send()
    }

    /// The favorites first, then the channels watched lately, forty at most.
    private func watchSet() async -> [ActivityChannel] {
        if !FavoritesStore.shared.isLoaded { await FavoritesStore.shared.load() }
        var seen = Set<String>()
        var channels: [ActivityChannel] = []
        let candidates = FavoritesStore.shared.channels.map { ActivityChannel(id: $0.id, login: $0.login, name: $0.displayName) }
            + WatchHistoryStore.shared.recent.map { ActivityChannel(id: $0.id, login: $0.login, name: $0.displayName) }
        for channel in candidates where seen.insert(channel.id).inserted {
            channels.append(channel)
        }
        return Array(channels.prefix(Self.watchLimit))
    }

    nonisolated struct Finding: Sendable {
        let channel: ActivityChannel
        let videos: [VideoOnDemand]
        let clips: [Clip]
        let segments: [ScheduleSegment]?
        let emotes: [EmoteProvider: [Emote]]
    }

    /// One channel's schedule, videos, clips of the last day and, for a favorite, its emotes on every service.
    nonisolated private static func look(at channel: ActivityChannel, since: Date, emotes: Bool, api: TwitchAPIClient, now: Date) async -> Finding {
        async let videos = try? api.videos(userID: channel.id, after: nil, first: 8).items
        async let clips = try? api.clips(broadcasterID: channel.id, after: nil, first: 20, since: now.addingTimeInterval(-ActivityRadar.clipWindow), until: nil).items
        async let segments = schedule(channel, api: api)
        var byProvider: [EmoteProvider: [Emote]] = [:]
        if emotes {
            async let twitch = try? api.channelEmotes(broadcasterID: channel.id)
            async let seventv = try? SevenTVSource().channelEmotes(twitchUserID: channel.id)
            async let bttv = try? BetterTTVSource().channelEmotes(twitchUserID: channel.id)
            async let ffz = try? FrankerFaceZSource().channelEmotes(twitchUserID: channel.id)
            for list in await [twitch, seventv, bttv, ffz] {
                for emote in list ?? [] { byProvider[emote.provider, default: []].append(emote) }
            }
        }
        return Finding(channel: channel, videos: await videos ?? [], clips: await clips ?? [], segments: await segments, emotes: byProvider)
    }

    /// A channel without a schedule answers 404, which means no segments; anything else failing means unknown.
    nonisolated private static func schedule(_ channel: ActivityChannel, api: TwitchAPIClient) async -> [ScheduleSegment]? {
        do {
            return try await api.schedule(broadcasterID: channel.id)
        } catch APIError.notFound {
            return []
        } catch {
            return nil
        }
    }

    /// Compares each service that answered with what it listed before, so one that failed this time is not read as
    /// every one of its emotes having been removed and later added again.
    private func noteEmotes(_ finding: Finding) -> LiveAlert? {
        guard !finding.emotes.isEmpty else { return nil }
        let keys = finding.emotes.keys.map { "\(finding.channel.id):\($0.rawValue)" }
        let known = keys.compactMap { state.emotes[$0] }
        let previous: Set<String>? = known.count == keys.count ? Set(known.joined()) : nil
        let current = finding.emotes.values.flatMap { $0 }
        let result = ActivityRadar.addedEmotes(previous: previous, current: current, channel: finding.channel, now: Date())
        for (provider, emotes) in finding.emotes {
            state.emotes["\(finding.channel.id):\(provider.rawValue)"] = emotes.map { "\($0.provider.rawValue):\($0.id)" }
        }
        return result.alert
    }

    /// Once a day: the games the viewer's channels played this month, asked of IGDB for anything coming out in the
    /// next week; what came out since the last check goes on the timeline.
    private func checkReleases(now: Date) async -> [LiveAlert] {
        if let last = state.lastReleaseCheck, now.timeIntervalSince(last) < Self.releaseInterval {
            return []
        }
        let games = state.tally.games(limit: 25)
        guard !games.isEmpty else { return [] }
        do {
            let igdb = try await api.igdbIDs(gameIDs: games.map(\.id))
            var channelsByIGDB: [Int: Int] = [:]
            for game in games {
                if let id = igdb[game.id] { channelsByIGDB[id] = game.channels }
            }
            guard !channelsByIGDB.isEmpty else { return [] }
            let from = Calendar.current.startOfDay(for: now).addingTimeInterval(-86_400)
            let query = ActivityRadar.releaseQuery(igdbIDs: Array(channelsByIGDB.keys).sorted(), from: from, to: now.addingTimeInterval(8 * 86_400))
            let releases = try await api.igdbReleases(query: query, channelsByIGDB: channelsByIGDB)
            let checkedBefore = state.lastReleaseCheck ?? from
            state.releases = releases
            state.lastReleaseCheck = now
            MidgarLog.info("activity releases: \(games.count) games, \(channelsByIGDB.count) on IGDB, \(releases.count) coming out", category: .app)
            return releases.filter { $0.date <= now && $0.date > checkedBefore.addingTimeInterval(-86_400) }.map(ActivityRadar.releaseAlert)
        } catch {
            MidgarLog.notice("activity releases not read: \(error)", category: .app)
            return []
        }
    }

    private func pruneReminders(now: Date) {
        state.reminders = state.reminders.filter { $0.value > now.addingTimeInterval(-3_600) }
    }

    private func save() {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        do {
            try JSONEncoder().encode(state).write(to: file, options: .atomic)
        } catch {
            MidgarLog.notice("activity radar not saved: \(error)", category: .persistence)
        }
    }

    #if DEBUG
    /// Shows a radar for a screenshot, in memory only.
    func poseForScreenshot(upcoming: [ActivityRadar.Upcoming], releases: [ActivityRadar.Release], status: ActivityRadar.TwitchStatus?, reminders: Set<String>) {
        isPosed = true
        state.upcoming = upcoming
        state.releases = releases
        state.reminders = Dictionary(uniqueKeysWithValues: reminders.map { ($0, Date()) })
        self.status = status
        changes.send()
    }
    #endif
}

/// One card in Activity's Coming Up row: a scheduled stream or a game coming out.
enum ComingUp: Hashable, Sendable {
    case stream(ActivityRadar.Upcoming)
    case release(ActivityRadar.Release)

    var date: Date {
        switch self {
        case .stream(let upcoming): upcoming.start
        case .release(let release): release.date
        }
    }

    var id: String {
        switch self {
        case .stream(let upcoming): "stream-\(upcoming.id)"
        case .release(let release): "release-\(release.id)"
        }
    }
}
