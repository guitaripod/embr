import Foundation
import EmbrCore
import MidgarCore

/// Everything Search shows before anything is typed, worked out by ``SearchHome`` from what this device knows and
/// four of Twitch's public lists: the viewer's watched channels that are live, the top 100 categories, live streams in
/// the viewer's categories, and the art those categories lack.
@MainActor
final class SearchHomeLoader {
    struct Result {
        let home: SearchHome
        let browse: [GameCategory]
        /// Twitch's biggest streams in a language the viewer reads, for a viewer Embr knows nothing about yet.
        let popular: [LiveStream]
        let avatars: [String: URL]
    }

    private let api: TwitchAPIProviding
    private(set) var last: Result?
    private var loadedAt: Date?

    /// How long a home stays as it is: long enough that coming back from a channel does not reshuffle it.
    static let freshFor: TimeInterval = 120

    init(api: TwitchAPIProviding) {
        self.api = api
    }

    var isFresh: Bool {
        loadedAt.map { Date().timeIntervalSince($0) < Self.freshFor } ?? false
    }

    func invalidate() {
        loadedAt = nil
    }

    func load() async -> Result? {
        let started = CFAbsoluteTimeGetCurrent()
        let store = SearchTasteStore.shared
        let favorites = FavoritesStore.shared.channels
        let watched = WatchHistoryStore.shared.recent
        let followedLive = FollowedLiveService.shared.liveStreams
        let favoritesLive = FavoritesLiveMonitor.shared.liveStreams
        let covered = Set((followedLive + favoritesLive).map(\.userID))
        let unchecked = Array(watched.map(\.id).filter { !covered.contains($0) }.prefix(100))
        let api = self.api

        async let watchedLiveCall = Self.attempt { try await api.streams(userIDs: unchecked) }
        async let topCall = Self.attempt { try await api.topCategories(after: nil, first: 100).items }
        let ownLive = followedLive + favoritesLive + (await watchedLiveCall ?? [])
        let top = await topCall ?? []
        store.recordTop(top)
        store.learnArt(top)

        let circle = SearchHome.Circle(
            favorites: Set(favorites.map(\.id)),
            followed: Set(followedLive.map(\.userID)),
            watched: watched.map(\.id))
        let blended = store.taste.blended(with: ownLive)
        let tasteIDs = blended.prefix(8).map(\.category.id)
        let known = Dictionary(top.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let missingArt = blended.prefix(SearchHome.categoriesLimit)
            .filter { $0.category.boxArtURLTemplate.isEmpty && known[$0.category.id] == nil }
            .map(\.category.id)
        async let tasteStreamsCall = Self.attempt { try await api.streams(gameIDs: tasteIDs, first: 100) }
        async let artCall = Self.attempt { missingArt.isEmpty ? [] : try await api.categories(ids: missingArt) }
        let tasteStreams = await tasteStreamsCall ?? []
        let art = await artCall ?? []
        store.learnArt(art)
        let artByID = known.merging(art.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let taste = blended.map { item in
            guard item.category.boxArtURLTemplate.isEmpty, let found = artByID[item.category.id] else { return item }
            return WeightedCategory(category: found, weight: item.weight)
        }

        let home = SearchHome.plan(
            circle: circle,
            ownLive: ownLive,
            taste: taste,
            tasteStreams: tasteStreams,
            rising: store.rankHistory.rising(in: top),
            languages: Locale.preferredLanguages)
        let popular = home.forYou.isEmpty ? await popularStreams(excluding: circle.all) : []
        let avatars = await avatars(for: home.jumpBackIn + home.forYou + popular)
        guard !top.isEmpty || !home.jumpBackIn.isEmpty || !home.forYou.isEmpty || !popular.isEmpty else { return nil }
        let result = Result(home: home, browse: Array(top.prefix(24)), popular: popular, avatars: avatars)
        last = result
        loadedAt = Date()
        MidgarLog.info(
            "search home in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms: \(home.jumpBackIn.count) own live, \(home.forYou.count) for you, \(home.yourCategories.count) categories, \(home.rising.count) rising, \(popular.count) popular, taste \(store.taste.entries.count)",
            category: .api)
        return result
    }

    /// The biggest streams now in a language the viewer reads, skipping their own channels: what a first visit sees in
    /// place of streams picked from a taste it has not shown yet.
    private func popularStreams(excluding known: Set<String>) async -> [LiveStream] {
        let api = self.api
        let streams = await Self.attempt { try await api.topStreams(after: nil, first: 60).items } ?? []
        let languages = Set(Locale.preferredLanguages.map(SearchRanking.baseLanguage))
        var seenCategories: [String: Int] = [:]
        return Array(streams
            .filter { !known.contains($0.userID) && !$0.isMature && languages.contains(SearchRanking.baseLanguage($0.language)) }
            .filter { stream in
                seenCategories[stream.gameID, default: 0] += 1
                return seenCategories[stream.gameID, default: 0] <= 2
            }
            .prefix(SearchHome.forYouLimit))
    }

    private func avatars(for streams: [LiveStream]) async -> [String: URL] {
        var found = FavoritesLiveMonitor.shared.avatars
        let missing = Array(Set(streams.map(\.userID)).subtracting(found.keys)).sorted()
        guard !missing.isEmpty else { return found }
        let api = self.api
        let users = await Self.attempt { try await api.users(ids: Array(missing.prefix(100))) } ?? []
        for user in users {
            if let url = user.profileImageURL { found[user.id] = url }
        }
        return found
    }

    /// One request's answer, or nil when it failed: a home with one list missing is still a home.
    nonisolated private static func attempt<Value: Sendable>(_ work: @Sendable () async throws -> Value) async -> Value? {
        do {
            return try await work()
        } catch {
            MidgarLog.error("search home request failed: \(error)", category: .api)
            return nil
        }
    }
}

/// What Search shows a scope.
enum SearchScope: Int, CaseIterable {
    case all
    case live
    case channels
    case categories

    var title: String {
        switch self {
        case .all: return String(localized: "All")
        case .live: return String(localized: "Live")
        case .channels: return String(localized: "Channels")
        case .categories: return String(localized: "Categories")
        }
    }

    var channelCount: Int {
        switch self {
        case .all: return 12
        case .live: return 24
        case .channels: return 40
        case .categories: return 0
        }
    }

    var categoryCount: Int {
        switch self {
        case .all: return 16
        case .live: return 8
        case .channels: return 0
        case .categories: return 40
        }
    }

    /// The scopes whose single list grows as the viewer reaches its end.
    var pages: Bool { self == .channels || self == .categories }
}

/// One search's answers from Twitch, page by page, with what makes them worth ranking: the live stream behind each
/// live channel, how many are watching each category, and the streams of the category the search names.
struct SearchResults {
    let query: String
    let scope: SearchScope
    var channelPages: [[ChannelInfo]] = []
    var channelCursor: String?
    var categoryPages: [[GameCategory]] = []
    var categoryCursor: String?
    var streams: [String: LiveStream] = [:]
    var categoryTotals: [String: CategoryLiveTotal] = [:]
    /// The biggest streams across the found categories, one page of them, and whether there were more.
    var gameStreams: [LiveStream] = []
    var gameStreamsFilledPage = false
    var spotlight: GameCategory?
    var spotlightStreams: [LiveStream] = []
    var failed = false

    var channels: [ChannelInfo] { channelPages.flatMap { $0 } }
    var categories: [GameCategory] { categoryPages.flatMap { $0 } }
    var isEmpty: Bool { channels.isEmpty && categories.isEmpty && spotlightStreams.isEmpty }
}

/// Runs a search against Twitch and enriches what it finds: two requests for the answers, then two more at once for
/// the live streams and the categories' audiences, and the matched category's own streams when that page left them
/// out.
@MainActor
struct SearchResultsLoader {
    let api: TwitchAPIProviding

    func search(_ query: String, scope: SearchScope) async -> SearchResults {
        let started = CFAbsoluteTimeGetCurrent()
        let api = self.api
        let liveOnly = scope == .live
        async let channelCall: Page<ChannelInfo>? = scope.channelCount == 0
            ? Page(items: []) : try? await api.searchChannels(query: query, liveOnly: liveOnly, after: nil, first: scope.channelCount)
        async let categoryCall: Page<GameCategory>? = scope.categoryCount == 0
            ? Page(items: []) : try? await api.searchCategories(query: query, after: nil, first: scope.categoryCount)
        let channelPage = await channelCall
        let categoryPage = await categoryCall
        var results = SearchResults(query: query, scope: scope)
        results.failed = channelPage == nil && categoryPage == nil
        results.channelPages = [channelPage?.items ?? []]
        results.channelCursor = channelPage?.cursor
        results.categoryPages = [categoryPage?.items ?? []]
        results.categoryCursor = categoryPage?.cursor
        await enrich(&results, channels: channelPage?.items ?? [], categories: categoryPage?.items ?? [])
        if scope == .all || scope == .live {
            await findSpotlight(&results)
        }
        MidgarLog.info(
            "search \(scope) in \(Int((CFAbsoluteTimeGetCurrent() - started) * 1000)) ms: \(results.channels.count) channels, \(results.categories.count) categories, \(results.streams.count) live, spotlight \(results.spotlight?.name ?? "none") with \(results.spotlightStreams.count)",
            category: .api)
        return results
    }

    /// The next page of the scope's one list, appended as a page of its own so what is on screen keeps its place.
    func more(_ results: SearchResults) async -> SearchResults {
        var next = results
        let api = self.api
        switch results.scope {
        case .channels:
            guard let cursor = results.channelCursor,
                  let page = try? await api.searchChannels(query: results.query, liveOnly: false, after: cursor, first: results.scope.channelCount)
            else { return results }
            next.channelPages.append(page.items)
            next.channelCursor = page.items.isEmpty ? nil : page.cursor
            await enrich(&next, channels: page.items, categories: [])
        case .categories:
            guard let cursor = results.categoryCursor,
                  let page = try? await api.searchCategories(query: results.query, after: cursor, first: results.scope.categoryCount)
            else { return results }
            next.categoryPages.append(page.items)
            next.categoryCursor = page.items.isEmpty ? nil : page.cursor
            await enrich(&next, channels: [], categories: page.items)
        case .all, .live:
            return results
        }
        return next
    }

    private func enrich(_ results: inout SearchResults, channels: [ChannelInfo], categories: [GameCategory]) async {
        let api = self.api
        let liveIDs = Array(channels.filter(\.isLive).map(\.id).prefix(100))
        let gameIDs = Array(categories.map(\.id).prefix(20))
        async let streamsCall = liveIDs.isEmpty ? [] : ((try? await api.streams(userIDs: liveIDs)) ?? [])
        async let gamesCall = gameIDs.isEmpty ? [] : ((try? await api.streams(gameIDs: gameIDs, first: 100)) ?? [])
        for stream in await streamsCall {
            results.streams[stream.userID] = stream
        }
        let gameStreams = await gamesCall
        results.categoryTotals.merge(SearchRanking.liveTotals(gameStreams)) { _, new in new }
        results.gameStreams += gameStreams
        results.gameStreamsFilledPage = results.gameStreamsFilledPage || gameStreams.count >= 100
    }

    /// Picks the category the search names, keeps its streams from the page already read, and asks for them on their
    /// own when that page was full of a bigger neighbour's.
    private func findSpotlight(_ results: inout SearchResults) async {
        let ranked = SearchRanking.categories(results.categories, query: results.query, live: results.categoryTotals)
        guard let spotlight = SearchRanking.spotlight(ranked) else { return }
        results.spotlight = spotlight.category
        var streams = results.gameStreams.filter { $0.gameID == spotlight.id }
        if streams.count < 6, results.gameStreamsFilledPage, let page = try? await api.streams(gameID: spotlight.id, after: nil, first: 12) {
            streams = page.items
        }
        results.spotlightStreams = Array(streams.prefix(12))
    }
}
