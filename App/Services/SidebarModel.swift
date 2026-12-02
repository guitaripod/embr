import UIKit
import Combine
import EmbrCore

/// What the iPad sidebar shows beside the app's rooms: the channel on screen, the chats kept open,
/// the favorites that are offline right now and what was watched last. The live channels are the
/// sidebar's own section, fed by ``LiveSidebarModel``, so this model never repeats one of them.
@MainActor
final class SidebarModel {
    enum Section: String {
        case nowPlaying
        case chats
        case favorites
        case recent
    }

    enum Kind: Equatable {
        case channel(id: String, login: String, name: String)
        case chat(id: String, login: String, name: String)
    }

    struct Row: Equatable {
        let id: String
        let title: String
        let subtitle: String?
        let symbol: String
        let badge: String?
        let alerts: Bool
        let kind: Kind
    }

    struct Group: Equatable {
        let section: Section
        let title: String
        let rows: [Row]
    }

    let changes = PassthroughSubject<[Group], Never>()
    private(set) var groups: [Group] = []

    private let favorites: FavoritesStore
    private let favoritesLive: FavoritesLiveMonitor
    private let followedLive: FollowedLiveService
    private let history: WatchHistoryStore
    private let chats: ChatsModel
    private let settings: SettingsStore
    private let nowPlaying: NowPlaying
    private var cancellables = Set<AnyCancellable>()
    private var rebuildScheduled = false
    private var started = false

    private static let recentLimit = 5
    private static let favoriteLimit = 8
    private static let chatLimit = 6

    init(
        favorites: FavoritesStore = .shared,
        favoritesLive: FavoritesLiveMonitor = .shared,
        followedLive: FollowedLiveService = .shared,
        history: WatchHistoryStore = .shared,
        chats: ChatsModel = .shared,
        settings: SettingsStore = .shared,
        nowPlaying: NowPlaying = .shared
    ) {
        self.favorites = favorites
        self.favoritesLive = favoritesLive
        self.followedLive = followedLive
        self.history = history
        self.chats = chats
        self.settings = settings
        self.nowPlaying = nowPlaying
    }

    func start() {
        guard !started else { return }
        started = true
        favorites.changes
            .map { _ in () }
            .merge(with: favoritesLive.changes, followedLive.changes, history.changes.map { _ in () })
            .merge(with: chats.changes, settings.changes.map { _ in () }, nowPlaying.changes.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                MainActor.assumeIsolated { self?.scheduleRebuild() }
            }
            .store(in: &cancellables)
        rebuild()
    }

    /// Several stores can change in one turn, as they do when a chat opens and stars a channel at
    /// once; the sidebar is rebuilt once and only when what it shows actually differs.
    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.rebuildScheduled = false
            self.rebuild()
        }
    }

    /// A channel's category, or its stream title when it has no category; nothing when neither.
    private static func subtitle(game: String, title: String) -> String? {
        if !game.isEmpty { return game }
        return title.isEmpty ? nil : title
    }

    private func rebuild() {
        let liveIDs = Set(favoritesLive.liveStreams.map(\.userID))
            .union(followedLive.liveStreams.map(\.userID))
        let openChatIDs = Set(chats.entries.map(\.id))
        var next: [Group] = []
        if let playing = nowPlaying.channel {
            next.append(Group(section: .nowPlaying, title: String(localized: "Now Playing"), rows: [
                Row(
                    id: "now." + playing.id,
                    title: playing.broadcasterName,
                    subtitle: Self.subtitle(game: playing.gameName, title: playing.title),
                    symbol: "waveform",
                    badge: nil,
                    alerts: true,
                    kind: .channel(id: playing.id, login: playing.broadcasterLogin, name: playing.broadcasterName)
                )
            ]))
        }
        if !chats.entries.isEmpty {
            let rows = chats.entries.prefix(Self.chatLimit).map { entry in
                let session = chats.session(for: entry.id)
                let unread = session?.unread ?? 0
                return Row(
                    id: "chat." + entry.id,
                    title: entry.name,
                    subtitle: "@" + entry.login,
                    symbol: "bubble.left.and.bubble.right",
                    badge: unread > 0 ? "\(unread)" : nil,
                    alerts: (session?.highlights ?? 0) > 0,
                    kind: .chat(id: entry.id, login: entry.login, name: entry.name)
                )
            }
            next.append(Group(section: .chats, title: String(localized: "Chats"), rows: Array(rows)))
        }
        let offlineFavorites = favorites.channels
            .filter { !liveIDs.contains($0.id) && !openChatIDs.contains($0.id) && $0.id != nowPlaying.channel?.id }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        if !offlineFavorites.isEmpty {
            let rows = offlineFavorites.prefix(Self.favoriteLimit).map { favorite in
                Row(
                    id: "favorite." + favorite.id,
                    title: favorite.displayName,
                    subtitle: "@" + favorite.login,
                    symbol: "star.fill",
                    badge: nil,
                    alerts: false,
                    kind: .channel(id: favorite.id, login: favorite.login, name: favorite.displayName)
                )
            }
            next.append(Group(section: .favorites, title: String(localized: "Favorites"), rows: Array(rows)))
        }
        if settings.current.showsRecentlyWatchedEnabled {
            let seen = Set(offlineFavorites.map(\.id))
            let recent = history.recent.filter {
                !liveIDs.contains($0.id) && !openChatIDs.contains($0.id) && !seen.contains($0.id) && $0.id != nowPlaying.channel?.id
            }
            if !recent.isEmpty {
                let rows = recent.prefix(Self.recentLimit).map { watched in
                    Row(
                        id: "recent." + watched.id,
                        title: watched.displayName,
                        subtitle: "@" + watched.login,
                        symbol: "clock",
                        badge: nil,
                        alerts: false,
                        kind: .channel(id: watched.id, login: watched.login, name: watched.displayName)
                    )
                }
                next.append(Group(section: .recent, title: String(localized: "Recently Watched"), rows: Array(rows)))
            }
        }
        guard next != groups else { return }
        groups = next
        changes.send(next)
    }
}
