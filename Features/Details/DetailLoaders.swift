import Foundation
import EmbrCore
import MidgarCore

/// Everything a game page shows, filled in as each source answers.
nonisolated struct GamePageData: Sendable, Equatable {
    var category: GameCategory
    var twitch: TwitchGameStats?
    var igdb: IGDBGameDetail?
    var steam: SteamGameDetail?
    var steamPlayers: Int?
    var reviews: SteamReviews?
    var article: GrokipediaArticle?
    var liveStreams: [LiveStream] = []
    var clips: [Clip] = []
    var finished = false

    var name: String { igdb?.name.isEmpty == false ? igdb?.name ?? category.name : category.name }
}

/// Everything a streamer's profile shows, filled in as each source answers.
nonisolated struct StreamerPageData: Sendable, Equatable {
    var login: String
    var profile: StreamerProfile?
    var user: TwitchUser?
    var schedule: [ScheduleSegment] = []
    var clips: [Clip] = []
    var article: GrokipediaArticle?
    var habits: StreamHabits?
    var finished = false
    var failed = false

    var id: String? { profile?.id ?? user?.id }
    var displayName: String { profile?.displayName ?? user?.displayName ?? login }
}

/// The sources behind game pages and streamer profiles, asked straight from the device: IGDB with Embr's app token,
/// Twitch's GQL, Steam's store, SteamSpy and Grokipedia. Finished pages are kept in memory, a few dozen for a quarter of
/// an hour, so going back and forth costs nothing; the answers that change slowly (store pages, reviews, articles) wait
/// on ``ResponseShelf`` for a day or a week, so a page opened again after a relaunch asks only for what is live.
@MainActor
final class DetailLoader {
    static let shared = DetailLoader()

    private let api: TwitchAPIProviding
    private let twitch: TwitchAPIClient
    private let web: HTTPTransport
    private nonisolated let shelf: ResponseShelf
    private var games = DetailMemory<GamePageData>()
    private var streamers = DetailMemory<StreamerPageData>()
    private var gameRuns = DetailRuns<GamePageData>()
    private var streamerRuns = DetailRuns<StreamerPageData>()

    /// Below this many followers a streamer is too small for an encyclopedia, and a namesake's article is the likelier match.
    static let articleFollowerFloor = 50_000

    init(api: TwitchAPIProviding = AppContainer.shared.api, twitch: TwitchAPIClient = .shared, web: HTTPTransport = URLSessionTransport.shared, shelf: ResponseShelf = .shared) {
        self.api = api
        self.shelf = shelf
        self.twitch = twitch
        self.web = web
    }

    private var isDemo: Bool {
        #if DEBUG
        return DemoWorld.isActive
        #else
        return false
        #endif
    }

    func cachedGame(_ id: String) -> GamePageData? { games.value(for: id) }

    /// Loads a game page, calling `update` each time another source has answered and once more when all have. Pages
    /// asked for while one is loading join it rather than asking every source again.
    func loadGame(_ category: GameCategory, update: @escaping @MainActor (GamePageData) -> Void) async {
        if let cached = games.value(for: category.id), cached.finished {
            update(cached)
            return
        }
        if let run = gameRuns.join(category.id, listener: update) {
            await run.value
            return
        }
        let task = Task { await self.runGame(category) }
        gameRuns.start(category.id, task: task, first: GamePageData(category: category), listener: update)
        await task.value
    }

    private func runGame(_ category: GameCategory) async {
        let update: @MainActor (GamePageData) -> Void = { [weak self] data in self?.gameRuns.publish(category.id, data) }
        let started = Date()
        var data = GamePageData(category: category)
        async let stats = twitchStats(gameID: category.id)
        async let live = liveStreams(gameID: category.id)
        async let igdbID = igdbID(gameID: category.id)
        data.twitch = await stats
        data.liveStreams = await live
        update(data)
        if let igdbID = await igdbID {
            data.igdb = await igdbGame(igdbID)
            update(data)
        }
        let name = data.name
        let clipIDs = data.twitch?.topClipIDs ?? []
        async let article = article(for: .game(name: name))
        async let clips = clips(ids: clipIDs)
        if let appID = data.igdb?.steamAppID {
            async let steam = steamDetail(appID)
            async let players = steamPlayers(appID)
            async let reviews = steamReviews(appID)
            data.steam = await steam
            data.steamPlayers = await players
            data.reviews = await reviews
            update(data)
        }
        data.clips = await clips
        data.article = await article
        data.finished = true
        games.store(data, for: category.id)
        update(data)
        gameRuns.finish(category.id)
        let shelved = await shelf.tally()
        MidgarLog.info(
            "game page \(category.id), shelf \(shelved.hits) read and \(shelved.misses) asked since launch: igdb \(data.igdb != nil), steam \(data.steam != nil), article \(data.article != nil), \(data.liveStreams.count) live, \(data.clips.count) clips in \(Int(Date().timeIntervalSince(started) * 1000)) ms",
            category: .api
        )
    }

    /// Loads a streamer's profile, calling `update` each time another source has answered and once more when all have.
    func loadStreamer(login: String, update: @escaping @MainActor (StreamerPageData) -> Void) async {
        let key = login.lowercased()
        if let cached = streamers.value(for: key), cached.finished {
            update(cached)
            return
        }
        if let run = streamerRuns.join(key, listener: update) {
            await run.value
            return
        }
        let task = Task { await self.runStreamer(key) }
        streamerRuns.start(key, task: task, first: StreamerPageData(login: key), listener: update)
        await task.value
    }

    private func runStreamer(_ key: String) async {
        let update: @MainActor (StreamerPageData) -> Void = { [weak self] data in self?.streamerRuns.publish(key, data) }
        let started = Date()
        var data = StreamerPageData(login: key)
        data.profile = await profile(login: key)
        if data.profile == nil { data.user = try? await api.user(login: key) }
        data.failed = data.profile == nil && data.user == nil
        if let profile = data.profile {
            data.habits = StreamHabits.read(profile.broadcasts, now: Date(), calendar: .current)
        }
        update(data)
        guard let id = data.id else {
            data.finished = true
            update(data)
            streamerRuns.finish(key)
            return
        }
        let wantsArticle = (data.profile?.followers ?? 0) >= Self.articleFollowerFloor
        let clipIDs = data.profile?.topClipIDs ?? []
        let subject = Grokipedia.Subject.streamer(login: key, displayName: data.displayName)
        let demo = isDemo
        async let schedule = demo ? [] : (try? await twitch.schedule(broadcasterID: id)) ?? []
        async let clips = clips(ids: clipIDs)
        async let article = wantsArticle ? article(for: subject) : nil
        data.schedule = await schedule.filter { $0.startTime > Date() && $0.canceledUntil == nil }
        data.clips = await clips
        data.article = await article
        data.finished = true
        streamers.store(data, for: key)
        update(data)
        streamerRuns.finish(key)
        let shelved = await shelf.tally()
        MidgarLog.info(
            "streamer page \(key), shelf \(shelved.hits) read and \(shelved.misses) asked since launch: profile \(data.profile != nil), \(data.profile?.broadcasts.count ?? 0) broadcasts, \(data.schedule.count) scheduled, article \(data.article != nil) in \(Int(Date().timeIntervalSince(started) * 1000)) ms",
            category: .api
        )
    }

    /// Twitch's category for an IGDB game, so a similar game or an expansion opens a page of its own.
    func category(igdbID: Int) async -> GameCategory? {
        guard !isDemo else { return nil }
        return try? await twitch.category(igdbID: igdbID)
    }

    /// The category a shared link names by Twitch's own address word for it.
    func category(slug: String) async -> GameCategory? {
        guard !isDemo else { return nil }
        let game = await send(TwitchDetailGQL.categoryRequest(slug: slug), what: "category") { try TwitchDetailGQL.decodeGame($0) }
        return game.map { GameCategory(id: $0.id, name: $0.name, boxArtURLTemplate: "") }
    }

    private func twitchStats(gameID: String) async -> TwitchGameStats? {
        guard !isDemo else { return nil }
        return await send(TwitchDetailGQL.gameRequest(id: gameID), what: "game stats") { try TwitchDetailGQL.decodeGame($0) }
    }

    private func profile(login: String) async -> StreamerProfile? {
        guard !isDemo else { return nil }
        return await send(TwitchDetailGQL.profileRequest(login: login), what: "profile") { try TwitchDetailGQL.decodeProfile($0) }
    }

    private func liveStreams(gameID: String) async -> [LiveStream] {
        (try? await api.streams(gameID: gameID, after: nil, first: 12).items) ?? []
    }

    private func igdbID(gameID: String) async -> Int? {
        guard !isDemo else { return nil }
        return (try? await twitch.igdbIDs(gameIDs: [gameID]))?[gameID]
    }

    private func igdbGame(_ id: Int) async -> IGDBGameDetail? {
        do {
            return try await twitch.igdbGame(igdbID: id)
        } catch {
            MidgarLog.notice("IGDB game \(id) failed: \(error)", category: .api)
            return nil
        }
    }

    private func clips(ids: [String]) async -> [Clip] {
        guard !ids.isEmpty, let found = try? await api.clips(ids: ids) else { return [] }
        let order = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return found.sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) }
    }

    private func steamDetail(_ appID: Int) async -> SteamGameDetail? {
        guard let url = SteamGameDetail.detailsURL(appID: appID, countryCode: Locale.current.region?.identifier) else { return nil }
        return await send(HTTPRequest(url: url, headers: ["Accept": "application/json"]), what: "steam \(appID)", keep: .day) {
            try SteamGameDetail.decode($0, appID: appID)
        }
    }

    private func steamPlayers(_ appID: Int) async -> Int? {
        guard let url = SteamGameDetail.playersURL(appID: appID) else { return nil }
        return await send(HTTPRequest(url: url), what: "steam players") { SteamGameDetail.decodePlayers($0) }
    }

    private func steamReviews(_ appID: Int) async -> SteamReviews? {
        guard let url = SteamGameDetail.reviewsURL(appID: appID) else { return nil }
        return await send(HTTPRequest(url: url), what: "steamspy", keep: .day) { SteamReviews.decode($0) }
    }

    /// Finds the subject's Grokipedia article: a search, then the best two titles that name it, kept only when the page
    /// is about the subject.
    private func article(for subject: Grokipedia.Subject) async -> GrokipediaArticle? {
        guard !isDemo, let searchURL = Grokipedia.searchURL(subject),
              let slugs = await send(HTTPRequest(url: searchURL), what: "grokipedia search", keep: .week, decode: { Grokipedia.candidates(fromSearch: $0, for: subject) })
        else { return nil }
        for slug in slugs.prefix(2) {
            guard let url = Grokipedia.pageURL(slug: slug) else { continue }
            if let article = await send(HTTPRequest(url: url), what: "grokipedia page", keep: .week, decode: { Grokipedia.article(fromPage: $0, for: subject) }) {
                return article
            }
        }
        return nil
    }

    /// Sends a request and reads its answer off the main thread: a Steam page or a Grokipedia article is tens of
    /// kilobytes to parse, which held an iPhone XS's main thread for frames at a time while the page was filling in.
    /// With `keep`, an answer the shelf holds that is younger than it is read instead, and every answer that reads is
    /// shelved, also one that names nothing (an article about someone else), so it is not asked again either.
    private nonisolated func send<T: Sendable>(_ request: HTTPRequest, what: String, keep: TimeInterval? = nil, decode: @Sendable (Data) throws -> T?) async -> T? {
        if let keep, let body = await shelf.body(for: request, maxAge: keep), let value = try? Optional(decode(body)) {
            return value
        }
        do {
            let response = try await web.send(request)
            guard response.isSuccess else {
                MidgarLog.notice("\(what): \(response.status)", category: .api)
                return nil
            }
            let value = try decode(response.body)
            if keep != nil { await shelf.keep(response.body, for: request) }
            return value
        } catch {
            if !(error is CancellationError) { MidgarLog.notice("\(what) failed: \(error)", category: .api) }
            return nil
        }
    }
}

/// The loads under way, each with what it has so far and the pages waiting on it.
@MainActor
struct DetailRuns<Value: Sendable> {
    private var runs: [String: (task: Task<Void, Never>, latest: Value, listeners: [@MainActor (Value) -> Void])] = [:]

    /// Adds a page to a load already under way and shows it what is there so far; nil when none is.
    mutating func join(_ key: String, listener: @escaping @MainActor (Value) -> Void) -> Task<Void, Never>? {
        guard let run = runs[key] else { return nil }
        runs[key]?.listeners.append(listener)
        listener(run.latest)
        return run.task
    }

    mutating func start(_ key: String, task: Task<Void, Never>, first: Value, listener: @escaping @MainActor (Value) -> Void) {
        runs[key] = (task, first, [listener])
    }

    mutating func publish(_ key: String, _ value: Value) {
        runs[key]?.latest = value
        runs[key]?.listeners.forEach { $0(value) }
    }

    mutating func finish(_ key: String) {
        runs[key] = nil
    }
}

/// A small in-memory cache: at most ``capacity`` entries, each for ``lifetime``, least recently read first out.
nonisolated struct DetailMemory<Value: Sendable>: Sendable {
    static var capacity: Int { 24 }
    static var lifetime: TimeInterval { 15 * 60 }

    private var entries: [String: (value: Value, stored: Date, read: Date)] = [:]

    mutating func value(for key: String, now: Date = Date()) -> Value? {
        guard let entry = entries[key] else { return nil }
        guard now.timeIntervalSince(entry.stored) < Self.lifetime else {
            entries[key] = nil
            return nil
        }
        entries[key]?.read = now
        return entry.value
    }

    mutating func store(_ value: Value, for key: String, now: Date = Date()) {
        entries = entries.filter { now.timeIntervalSince($0.value.stored) < Self.lifetime }
        entries[key] = (value, now, now)
        while entries.count > Self.capacity, let oldest = entries.min(by: { $0.value.read < $1.value.read })?.key {
            entries[oldest] = nil
        }
    }
}
