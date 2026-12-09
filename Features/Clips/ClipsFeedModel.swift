import Combine
import EmbrCore
import Foundation
import MidgarCore

/// What the Clips room knows: the channels someone follows, the clips fetched from a rolling sweep
/// of them, and the tape those clips compose into. The sweep exists because Twitch has no clips
/// endpoint that spans channels — it takes one broadcaster at a time — so the room asks the twenty
/// channels that have waited longest, live ones first, and the whole follow list comes round every
/// few minutes of viewing.
@MainActor
final class ClipsFeedModel {
    enum State: Equatable {
        case idle
        case signedOut
        case loading
        case ready
        /// The room has nothing to play in this order and is asking the next channels for clips.
        case checking
        case failed
    }

    let tapeSubject = PassthroughSubject<[Clip], Never>()
    let stateSubject = PassthroughSubject<State, Never>()
    let moreSubject = PassthroughSubject<[Clip], Never>()

    private(set) var tape: [Clip] = []
    private(set) var mode: ClipFeedMode = .fresh
    private(set) var state: State = .idle
    private(set) var newCount = 0
    private(set) var channelCount = 0
    private(set) var hasMore = false
    /// Channels the sweep has not asked since this session started, so the room can say whether
    /// looking again could find anything.
    private(set) var unswept = 0

    private let api: TwitchAPIProviding
    private let auth: AuthService
    private let database: DatabaseManager

    private var pool: [Clip] = []
    private var seen: Set<String> = []
    private var swept: [String: Date] = [:]
    private var recent: [String] = []
    private var follows: [FollowedChannel] = []
    private var userID: String?
    private var sweepTask: Task<Void, Never>?
    private var generation = 0

    private static let sweepBatch = 20
    private static let sweepParallel = 5
    private static let sweepWindow: TimeInterval = 7 * 24 * 60 * 60
    private static let followPages = 3
    private static let followPageSize = 100
    private static let clipPageSize = 20

    init(
        api: TwitchAPIProviding = TwitchAPIClient.shared,
        auth: AuthService = .shared,
        database: DatabaseManager = .shared
    ) {
        self.api = api
        self.auth = auth
        self.database = database
    }

    /// Reads what the last sessions remembered and fills the tape. Cheap when the pool is already
    /// warm: only the compose runs, and the sweep continues in the background.
    func start() async {
        guard state == .idle || state == .failed else { return }
        state = .loading
        stateSubject.send(.loading)
        seen = await database.clipSeenIDs()
        swept = await database.clipSweepDates()
        recent = await database.recentlyShownBroadcasters(limit: ClipTapeRules().quietAfter)
        guard let user = await auth.currentUser() else {
            userID = nil
            state = .signedOut
            stateSubject.send(.signedOut)
            return
        }
        userID = user.id
        await loadFollows(userID: user.id)
        await sweep()
    }

    /// Pull-to-refresh, and the second half of a first launch: the channels that have waited longest
    /// go first, so a sweep never spends its twenty requests on the same twenty channels.
    func sweep() async {
        guard let userID else { return }
        generation += 1
        let generation = generation
        sweepTask?.cancel()
        if follows.isEmpty { await loadFollows(userID: userID) }
        let order = await sweepOrder(userID: userID)
        unswept = max(0, follows.count - swept.count)
        guard !order.isEmpty else {
            state = .ready
            stateSubject.send(.ready)
            return
        }
        for chunk in stride(from: 0, to: order.count, by: Self.sweepParallel).map({ start in
            Array(order[start..<min(start + Self.sweepParallel, order.count)])
        }) {
            guard !Task.isCancelled, generation == self.generation else { return }
            let pages = await clips(for: chunk, now: Date())
            guard !Task.isCancelled, generation == self.generation else { return }
            absorb(pages)
            await database.recordClipSweep(broadcasterIDs: chunk)
            for id in chunk { swept[id] = Date() }
            recompose(publishing: false)
            if state != .ready {
                state = .ready
                stateSubject.send(.ready)
            }
        }
        hasMore = pool.count > tape.count
    }

    /// Changes the order and, when that order has nothing to play in what has already been fetched,
    /// asks the next channels before saying so: a viewer who switches to Top expects Top, not an
    /// empty screen because the last sweep happened to cover the wrong twenty channels.
    func setMode(_ mode: ClipFeedMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        recompose(publishing: true)
        guard tape.isEmpty else { return }
        state = .checking
        stateSubject.send(.checking)
        Task { [weak self] in
            guard let self else { return }
            await self.sweep()
            if self.state == .checking {
                self.state = .ready
                self.stateSubject.send(.ready)
            }
            self.recompose(publishing: true)
        }
    }

    /// Looks for clips again, for the button under an empty order and for the end card.
    func checkAgain() {
        state = .checking
        stateSubject.send(.checking)
        Task { [weak self] in
            guard let self else { return }
            await self.sweep()
            if self.state == .checking {
                self.state = .ready
                self.stateSubject.send(.ready)
            }
            self.recompose(publishing: true)
        }
    }

    /// Whether anything has been fetched for this order at all, which separates "you have seen
    /// everything" from "there is nothing in this window".
    var poolIsEmpty: Bool { pool.isEmpty }

    #if DEBUG
    func poseEmptyForScreenshot() {
        pool = []
        tape = []
        newCount = 0
        state = .ready
        stateSubject.send(.ready)
        tapeSubject.send([])
    }
    #endif

    /// Records that a clip has been on screen long enough to count, which is what keeps it from
    /// coming back on any device that has this store.
    func markShown(_ clip: Clip, watched: Double, completed: Bool) async {
        guard seen.insert(clip.id).inserted else { return }
        await database.recordClipSeen(
            clipID: clip.id, broadcasterID: clip.broadcasterID, watched: watched, completed: completed)
        recent.append(clip.broadcasterID)
        if recent.count > ClipTapeRules().quietAfter * 2 {
            recent.removeFirst(recent.count - ClipTapeRules().quietAfter)
        }
    }

    /// More clips once the tape runs out: the next twenty channels of the sweep, composed the same
    /// way, returned as the page the pager appends.
    func page() async -> [Clip] {
        let before = Set(pool.map(\.id))
        await sweep()
        let fresh = pool.filter { !before.contains($0.id) }
        let tapeIDs = Set(tape.map(\.id))
        return ClipTape
            .compose(mode: mode, pool: fresh, seen: seen, recent: recent, now: Date(), limit: fresh.count)
            .filter { !tapeIDs.contains($0.id) }
    }

    private func loadFollows(userID: String) async {
        var collected: [FollowedChannel] = []
        var cursor: String?
        var pages = 0
        repeat {
            guard let page = try? await api.followedChannels(userID: userID, after: cursor, first: Self.followPageSize) else { break }
            collected.append(contentsOf: page.items)
            cursor = page.cursor
            pages += 1
        } while cursor != nil && pages < Self.followPages
        follows = collected
        channelCount = collected.count
    }

    private func sweepOrder(userID: String) async -> [String] {
        let liveIDs = Set(((try? await api.followedStreams(userID: userID, after: nil, first: 100))?.items ?? []).map(\.userID))
        return follows
            .map(\.id)
            .sorted { left, right in
                let leftLive = liveIDs.contains(left)
                let rightLive = liveIDs.contains(right)
                if leftLive != rightLive { return leftLive }
                let leftSwept = swept[left] ?? .distantPast
                let rightSwept = swept[right] ?? .distantPast
                if leftSwept != rightSwept { return leftSwept < rightSwept }
                return left < right
            }
            .prefix(Self.sweepBatch)
            .map { $0 }
    }

    private func clips(for broadcasterIDs: [String], now: Date) async -> [(String, [Clip])] {
        let api = self.api
        let since = now.addingTimeInterval(-Self.sweepWindow)
        let pageSize = Self.clipPageSize
        return await withTaskGroup(of: (String, [Clip]).self) { group in
            for id in broadcasterIDs {
                group.addTask {
                    let page = try? await api.clips(
                        broadcasterID: id, after: nil, first: pageSize, since: since, until: nil)
                    return (id, page?.items ?? [])
                }
            }
            var collected: [(String, [Clip])] = []
            for await result in group { collected.append(result) }
            return collected
        }
    }

    private func absorb(_ pages: [(String, [Clip])]) {
        var known = Set(pool.map(\.id))
        for (_, clips) in pages {
            for clip in clips where known.insert(clip.id).inserted {
                pool.append(clip)
            }
        }
    }

    private func recompose(publishing: Bool) {
        let wasEmpty = tape.isEmpty
        let rules = ClipTapeRules()
        tape = ClipTape.compose(mode: mode, pool: pool, seen: seen, recent: recent, now: Date(), limit: 60, rules: rules)
        newCount = ClipTape.unseenCount(mode: mode, pool: pool, seen: seen, now: Date(), rules: rules)
        hasMore = tape.count < newCount
        if publishing {
            tapeSubject.send(tape)
        } else if wasEmpty, !tape.isEmpty, state == .ready {
            stateSubject.send(.ready)
        }
    }
}
