import Foundation
import Combine
import EmbrCore
import MidgarCore

/// New from Favorites: the latest past broadcast or highlight of each favorite channel from the last week that the
/// viewer has not started. Asks Twitch for each favorite's three newest videos, six channels at a time, at most once
/// every fifteen minutes, for the favorites starred last first.
@MainActor
final class LibraryFreshModel {
    static let shared = LibraryFreshModel()

    let changes = PassthroughSubject<Void, Never>()
    private(set) var videos: [VideoOnDemand] = []
    private(set) var isLoading = false

    private let api: any TwitchAPIProviding
    private let favorites: FavoritesStore
    private var fetched: [VideoOnDemand] = []
    private var fetchedFor: Set<String> = []
    private var lastLoad: Date?
    #if DEBUG
    private var isPosed = false
    #endif

    static let refreshInterval: TimeInterval = 15 * 60
    static let channelLimit = 30
    private nonisolated static let concurrency = 6

    init(api: any TwitchAPIProviding = AppContainer.shared.api, favorites: FavoritesStore = .shared) {
        self.api = api
        self.favorites = favorites
    }

    /// Asks again when the favorites changed or the last answer is older than ``refreshInterval``, or always when
    /// `force` is set.
    func refresh(force: Bool = false) {
        #if DEBUG
        if isPosed { return }
        #endif
        let channels = Array(favorites.channels.prefix(Self.channelLimit))
        let ids = Set(channels.map(\.id))
        let stale = lastLoad.map { Date().timeIntervalSince($0) > Self.refreshInterval } ?? true
        guard !isLoading, force || stale || ids != fetchedFor else {
            arrange()
            return
        }
        guard !channels.isEmpty else {
            fetched = []
            fetchedFor = []
            arrange()
            return
        }
        isLoading = true
        let api = api
        let started = Date()
        Task { [weak self] in
            let found = await Self.latestVideos(of: channels.map(\.id), api: api)
            guard let self else { return }
            self.isLoading = false
            self.lastLoad = Date()
            self.fetched = found
            self.fetchedFor = ids
            self.arrange()
            MidgarLog.info("library fresh: \(self.videos.count) new of \(found.count) videos from \(channels.count) favorites in \(Int(Date().timeIntervalSince(started) * 1000)) ms", category: .api)
        }
    }

    /// Orders what was fetched again, as a video started since then leaves the shelf.
    func arrange() {
        #if DEBUG
        if isPosed { return }
        #endif
        let started = Set(LibraryStore.shared.progress.keys)
        let next = LibraryShelf.fresh(fetched, favorites: Set(favorites.channels.map(\.id)), started: started, now: Date())
        guard next != videos else { return }
        videos = next
        changes.send()
    }

    #if DEBUG
    func seedForScreenshots(_ posed: [VideoOnDemand]) {
        isPosed = true
        videos = posed
        changes.send()
    }
    #endif

    private nonisolated static func latestVideos(of ids: [String], api: any TwitchAPIProviding) async -> [VideoOnDemand] {
        await withTaskGroup(of: [VideoOnDemand].self) { group in
            var found: [VideoOnDemand] = []
            var next = 0
            func enqueue() {
                guard next < ids.count else { return }
                let id = ids[next]
                next += 1
                group.addTask {
                    do {
                        return try await api.videos(userID: id, after: nil, first: 3).items
                    } catch {
                        MidgarLog.notice("library fresh: videos of \(id) failed: \(error)", category: .api)
                        return []
                    }
                }
            }
            for _ in 0..<concurrency { enqueue() }
            for await batch in group {
                found += batch
                enqueue()
            }
            return found
        }
    }
}
