import Combine
import EmbrCore
import Foundation
import MidgarCore

/// What one fill did, for the log and for telling a total failure apart from a follow graph that
/// simply has no clips in the window.
private struct ClipFillOutcome: Sendable {
    var batches = 0
    var channels = 0
    var requests = 0
    var failures = 0
    var added = 0
    var elapsedMs = 0
    /// The follow list could not be read, which leaves the sweep with no channels to ask at all.
    var followsFailed = false

    /// Every request that left this fill failed, which is the difference between nothing to fetch
    /// and nothing answering. A fill that never got as far as a channel because the follow list did
    /// not load failed too.
    var allRequestsFailed: Bool {
        if followsFailed && requests == 0 { return true }
        return requests > 0 && failures == requests
    }
}

/// One channel's answer inside a fill, kept with whether the request worked so that a failed ask is
/// never mistaken for a channel with no clips.
private struct ClipRequest: Sendable {
    let broadcasterID: String
    let clips: [Clip]
    let succeeded: Bool
}

/// What the Clips room knows: the channels someone follows, the clips fetched from a rolling sweep
/// of them, and the tape those clips compose into. The sweep exists because Twitch has no clips
/// endpoint that spans channels — it takes one broadcaster at a time — so the room keeps a pool of
/// everything it has ever fetched, asks the channels that are least covered for the current order,
/// and fills the tape up again before the viewer reaches the end of it.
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

    /// How much playable material this order has left, which is what the room says when the tape runs
    /// out: an honest answer instead of a retry button that looks like an error.
    enum Supply: Equatable {
        /// Nothing has ever been fetched for the channels someone follows.
        case noClips
        /// A fill is running and the tape has less than the floor of unseen clips.
        case filling
        /// Everything fetched for this order has been seen, but channels are still waiting to be
        /// asked: the room offers to look through them instead of calling itself finished.
        case channels
        /// Every followed channel has been asked for this order's window and every clip has been seen.
        case caughtUp
        /// Every request in the last fill failed and there is nothing in the pool to play.
        case failed
        /// There is unseen content, or channels this order has not asked yet.
        case plenty
    }

    let tapeSubject = PassthroughSubject<[Clip], Never>()
    let stateSubject = PassthroughSubject<State, Never>()
    let moreSubject = PassthroughSubject<[Clip], Never>()
    /// The follow list arrived or who on it is live changed, so the pages already on screen can link
    /// their channels again.
    let linksSubject = PassthroughSubject<Void, Never>()

    private(set) var tape: [Clip] = []
    private(set) var mode: ClipFeedMode = .fresh
    private(set) var state: State = .idle
    private(set) var supply: Supply = .noClips
    private(set) var replayGeneration = 0
    private(set) var newCount = 0
    private(set) var channelCount = 0
    private(set) var hasMore = false
    /// How many followed channels this order still has to ask, so the room can offer the next real
    /// action rather than another attempt at nothing.
    private(set) var unswept = 0

    private let api: TwitchAPIProviding
    private let auth: AuthService
    private let database: DatabaseManager

    /// Everything fetched for the followed channels, persisted between sessions and the only source
    /// the tape composes from.
    private var pool: [Clip] = []
    private var seen: Set<String> = []
    /// When each channel was last asked, and how far back that ask reached, which together say
    /// whether the channel is covered for an order's window.
    private var swept: [String: Date] = [:]
    private var sweptSince: [String: Date] = [:]
    private var recent: [String] = []
    private var follows: [FollowedChannel] = []
    /// Whether the follow list was read this session, which tells an account that follows nobody
    /// apart from a follow list that never loaded.
    private var followsLoaded = false
    private var liveIDs: Set<String> = []
    /// The followed channels live right now, most watched first, as Twitch last said.
    private var liveStreams: [LiveStream] = []
    private var liveIDsFetchedAt: Date?
    private var userID: String?
    private var storedStateLoaded = false
    private var prewarmed = false
    private var holdsFill = false
    private var hasFilled = false
    private var fillTask: Task<ClipFillOutcome, Never>?
    private var fillID = 0
    private var generation = 0
    /// Every clip the feed has been handed: the tape it adopted and every page since, so a page never
    /// repeats one.
    private var issued: Set<String> = []
    private var publishedTapeIDs: [String] = []
    private var publishedMode: ClipFeedMode?
    private var lastFillAllFailed = false
    /// How many fills in a row have run automatically to refill an empty room.
    private var automaticFills = 0
    /// Whether what is on screen is a replay, which a fill must not replace with the unseen pile.
    private var replaying = false

    /// The sweep's shape: twenty channels a batch and five requests in flight, which keeps a fill
    /// inside a small fraction of Twitch's points bucket.
    private static let sweepBatch = 20
    private static let sweepParallel = 5
    /// One channel's page is as large as Helix allows, so a single request fills as much of the pool
    /// as it can.
    private static let clipPageSize = 60
    /// Below this many unseen clips the tape is short enough that a fill starts topping it up.
    private static let supplyFloor = 12
    /// One fill asks at most four batches, which covers eighty channels in a pull-to-refresh.
    private static let sweepBatchesPerFill = 4
    private static let poolCap = 6_000
    private static let poolAge: TimeInterval = 120 * 24 * 60 * 60
    /// A channel already covered for an order's window is not asked again until this long has passed.
    private static let refreshInterval: TimeInterval = 6 * 60 * 60
    private static let pageSize = 20
    private static let pageFillBatches = 3
    /// How many fills in a row the room runs on its own while it has nothing to play, which leaves a
    /// sparse graph searched rather than merely reported, without sweeping the whole follow list
    /// again and again behind a spinner.
    private static let automaticFillLimit = 3
    /// Who is live moves quickly, but not quickly enough to re-ask on every batch.
    private static let liveCacheInterval: TimeInterval = 5 * 60
    private static let followPages = 3
    private static let followPageSize = 100
    private static let tapeLimit = 60

    init(
        api: TwitchAPIProviding = TwitchAPIClient.shared,
        auth: AuthService = .shared,
        database: DatabaseManager = .shared
    ) {
        self.api = api
        self.auth = auth
        self.database = database
    }

    /// Reads what the last sessions left behind and fills the tape. Cheap when the pool is already
    /// warm: the stored clips play at once and the sweep continues behind them.
    func start() async {
        guard state == .idle || state == .failed || state == .signedOut else { return }
        if state == .signedOut {
            follows = []
            followsLoaded = false
            liveIDs = []
            liveStreams = []
            liveIDsFetchedAt = nil
        }
        replaying = false
        automaticFills = 0
        state = .loading
        stateSubject.send(.loading)
        await loadStoredState()
        guard let user = await auth.currentUser() else {
            userID = nil
            state = .signedOut
            stateSubject.send(.signedOut)
            return
        }
        userID = user.id
        publishWarmTape()
        guard !holdsFill else { return }
        _ = await fill(maxBatches: Self.sweepBatchesPerFill)
    }

    /// Holds the network fill until the gate is open. The stored tape is already on screen, so the first clip never has
    /// to share the gate's frames with a sweep of the follow list.
    func holdFill() {
        holdsFill = true
    }

    func releaseFill() {
        guard holdsFill else { return }
        holdsFill = false
        guard !hasFilled, state == .loading || state == .ready || state == .checking else { return }
        Task { [weak self] in
            guard let self else { return }
            _ = await self.fill(maxBatches: Self.sweepBatchesPerFill)
        }
    }

    /// Pull-to-refresh, and the retry under a failure: asks the channels this order has waited
    /// longest for, replacing whatever fill was already running. A person who asks on purpose may
    /// ask again inside the refresh interval, so a pull always spends its requests.
    func sweep() async {
        guard userID != nil else { return }
        generation += 1
        automaticFills = 0
        cancelFill()
        _ = await fill(maxBatches: Self.sweepBatchesPerFill, forceRefresh: true)
    }

    /// Loads the stored tape and starts the first clips' URL lookups before the room is opened, so the first clip is
    /// ready to play when the gate opens instead of doing that work under it. It never publishes or sweeps.
    func prewarm() async {
        guard !prewarmed, state == .idle else { return }
        prewarmed = true
        guard await auth.currentUser() != nil else { return }
        let began = Date()
        await loadStoredState()
        guard !tape.isEmpty else {
            MidgarLog.info("clips prewarm: no stored tape", category: .playback)
            return
        }
        let first = Array(tape.prefix(3))
        await ClipSourceCache.shared.prefetch(first)
        let ms = Int(Date().timeIntervalSince(began) * 1000)
        MidgarLog.info("clips prewarm: \(tape.count) warm clips, \(first.count) resolving, \(ms) ms", category: .playback)
    }

    /// Changes the order and shows what the stored pool already holds for it, which on a warm store is
    /// clips rather than an empty screen. Only an order the pool cannot serve at all asks the network.
    func setMode(_ mode: ClipFeedMode) {
        guard self.mode != mode else { return }
        self.mode = mode
        replaying = false
        generation += 1
        automaticFills = 0
        cancelFill()
        let now = Date()
        tape = composeTape(now: now)
        issued = Set(tape.map(\.id))
        refreshCounts(now: now)
        if tape.isEmpty, userID != nil {
            supply = .filling
            state = .checking
            stateSubject.send(.checking)
            sendTape()
            Task { [weak self] in
                guard let self else { return }
                _ = await self.fill(maxBatches: Self.sweepBatchesPerFill)
            }
        } else {
            settleSupply()
            sendTape()
        }
    }

    /// Looks for clips again, for the action under an empty order and for the end card.
    func checkAgain() {
        Task { [weak self] in
            await self?.sweep()
        }
    }

    /// How many channels one check asks, which is what the room's "Check N more channels" promises:
    /// four batches of twenty, bounded by the follow list itself.
    var channelsPerCheck: Int {
        min(follows.count, Self.sweepBatch * Self.sweepBatchesPerFill)
    }

    /// Whether the store holds anything this order can play again, the only honest condition for
    /// offering the best of what has been fetched a second time. A pool of clips older than the
    /// order's window replays to nothing, so the offer has to look through the same window the tape
    /// does rather than at the pool alone.
    var canReplay: Bool {
        guard !pool.isEmpty else { return false }
        return ClipTape.unseenCount(mode: mode, pool: pool, seen: [], now: Date(), rules: ClipTapeRules()) > 0
    }

    /// Replays the pool as if nothing had been watched, in the current order and without touching the
    /// seen store. An order whose window holds nothing leaves the room where it was: an empty replay
    /// would tear the room down and offer the same button again.
    func replayTape() {
        let now = Date()
        let replay = ClipTape.replay(mode: mode, pool: pool, now: now, limit: Self.tapeLimit, rules: ClipTapeRules())
        guard !replay.isEmpty else {
            settleSupply()
            return
        }
        replayGeneration += 1
        replaying = true
        generation += 1
        automaticFills = 0
        cancelFill()
        tape = replay
        issued = Set(tape.map(\.id))
        refreshCounts(now: now)
        supply = .plenty
        state = .ready
        stateSubject.send(.ready)
        sendTape(force: true)
    }

    #if DEBUG
    /// Poses the room with nothing fetched, for a capture of its empty state.
    func poseEmptyForScreenshot() {
        pool = []
        tape = []
        issued = []
        replaying = false
        newCount = 0
        channelCount = 0
        unswept = 0
        hasMore = false
        supply = .noClips
        publishedMode = mode
        publishedTapeIDs = []
        state = .ready
        stateSubject.send(.ready)
        tapeSubject.send([])
    }

    /// Poses the room as if everything fetched had been watched, for a capture of its caught-up state.
    func poseCaughtUpForScreenshot() {
        seen.formUnion(pool.map(\.id))
        tape = []
        issued = []
        replaying = false
        newCount = 0
        channelCount = 0
        unswept = 0
        hasMore = false
        supply = .caughtUp
        publishedMode = mode
        publishedTapeIDs = []
        state = .ready
        stateSubject.send(.ready)
        tapeSubject.send([])
    }
    #endif

    /// Records how much of a clip was really played once it leaves the screen. Only a clip that
    /// stayed long enough to count is written: one swiped past sooner stays unseen.
    /// Where a clip's channel lives, once the follow list has given its login: the page under the clip
    /// opens it, and says so when the channel is live right now.
    func link(for broadcasterID: String) -> ClipChannelLink? {
        guard let channel = follows.first(where: { $0.id == broadcasterID }) else { return nil }
        return ClipChannelLink(
            id: channel.id, login: channel.broadcasterLogin, name: channel.broadcasterName,
            isLive: liveIDs.contains(channel.id))
    }

    /// A followed channel that is live right now, for the end of the tape: the one just watched when it
    /// is live, otherwise the most watched.
    func liveLink(preferring broadcasterID: String?) -> ClipChannelLink? {
        if let broadcasterID, liveIDs.contains(broadcasterID), let link = link(for: broadcasterID) { return link }
        guard let stream = liveStreams.first else { return nil }
        return ClipChannelLink(id: stream.userID, login: stream.userLogin, name: stream.userName, isLive: true)
    }

    func markWatched(_ clip: Clip, watched: Double, completed: Bool) async {
        guard seen.contains(clip.id) else { return }
        await database.recordClipSeen(
            clipID: clip.id, broadcasterID: clip.broadcasterID, watched: watched, completed: completed)
    }

    /// Records that a clip has been on screen long enough to count, which is what keeps it from
    /// coming back on any device that has this store, and starts a background fill when the unseen
    /// pile has run down to the floor.
    func markShown(_ clip: Clip, watched: Double, completed: Bool) async {
        guard seen.insert(clip.id).inserted else { return }
        await database.recordClipSeen(
            clipID: clip.id, broadcasterID: clip.broadcasterID, watched: watched, completed: completed)
        recent.append(clip.broadcasterID)
        if recent.count > ClipTapeRules().quietAfter * 2 {
            recent.removeFirst(recent.count - ClipTapeRules().quietAfter)
        }
        let now = Date()
        refreshCounts(now: now)
        if unseenCount(now: now) <= Self.supplyFloor {
            topUp()
        }
    }

    /// More clips once the tape runs out: the next twenty from the whole pool for this order,
    /// excluding everything the feed already holds. A short page keeps asking before it admits the
    /// order is exhausted, and `hasMore` stays truthful either way.
    func page() async -> [Clip] {
        var next = composePage(now: Date())
        var batches = 0
        while next.count < Self.pageSize, batches < Self.pageFillBatches {
            let outcome = await fill(maxBatches: 1)
            batches += 1
            guard outcome.batches > 0 else { break }
            next = composePage(now: Date())
        }
        guard !next.isEmpty else {
            refreshCounts(now: Date())
            return []
        }
        issued.formUnion(next.map(\.id))
        refreshCounts(now: Date())
        return next
    }

    /// Reads the seen store, the sweep calendar, the recent broadcasters and the stored pool before a
    /// single network call, then composes what they can play.
    private func loadStoredState() async {
        guard !storedStateLoaded else { return }
        storedStateLoaded = true
        let rules = ClipTapeRules()
        seen = await database.clipSeenIDs()
        swept = await database.clipSweepDates()
        sweptSince = await database.clipSweepWindows()
        recent = await database.recentlyShownBroadcasters(limit: rules.quietAfter)
        let now = Date()
        pool = await database.clipPool(since: now.addingTimeInterval(-Self.poolAge), limit: Self.poolCap)
        tape = composeTape(now: Date())
        refreshCounts(now: Date())
    }

    /// Hands the room the tape the stored pool already composes, so a warm launch plays at once
    /// instead of waiting for a sweep.
    private func publishWarmTape() {
        guard !tape.isEmpty else { return }
        let now = Date()
        issued = Set(tape.map(\.id))
        publishedMode = mode
        publishedTapeIDs = tape.map(\.id)
        refreshCounts(now: now)
        supply = resolveSupply()
        state = .ready
        stateSubject.send(.ready)
        tapeSubject.send(tape)
    }

    /// Runs one fill, or joins the one already running so two never overlap. `maxBatches` bounds the
    /// fill this call starts; a joined fill answers with what that one did.
    private func fill(maxBatches: Int, forceRefresh: Bool = false) async -> ClipFillOutcome {
        if let running = fillTask {
            return await running.value
        }
        return await startFill(maxBatches: maxBatches, forceRefresh: forceRefresh).value
    }

    private func startFill(maxBatches: Int, forceRefresh: Bool = false) -> Task<ClipFillOutcome, Never> {
        fillID += 1
        hasFilled = true
        let id = fillID
        let task = Task { [weak self] in
            guard let self else { return ClipFillOutcome() }
            let outcome = await self.runFill(maxBatches: maxBatches, forceRefresh: forceRefresh)
            if self.fillID == id {
                self.fillTask = nil
                self.continueFillIfNeeded(outcome)
            }
            return outcome
        }
        fillTask = task
        return task
    }

    /// Keeps asking while the room has nothing on screen and channels are left: a follow graph is
    /// wider than one fill, and a viewer looking at an empty room wants it searched rather than told
    /// to wait. A fill whose requests all failed, or a tape with something on it, stops the chain.
    private func continueFillIfNeeded(_ outcome: ClipFillOutcome) {
        guard tape.isEmpty, state != .failed else {
            automaticFills = 0
            return
        }
        guard automaticFills < Self.automaticFillLimit else { return }
        guard outcome.batches > 0, outcome.failures == 0 else { return }
        guard !followsLoaded || unswept > 0 else { return }
        automaticFills += 1
        _ = startFill(maxBatches: Self.sweepBatchesPerFill)
    }

    /// Keeps the tape ahead of the viewer with a background fill the room and the pager can join
    /// rather than race.
    private func topUp() {
        guard fillTask == nil else { return }
        _ = startFill(maxBatches: Self.sweepBatchesPerFill)
    }

    private func cancelFill() {
        fillTask?.cancel()
        fillTask = nil
        fillID += 1
    }

    /// The single fill path: asks up to `maxBatches` batches of the channels this order still needs,
    /// stops as soon as enough unseen clips are waiting, and never publishes results that a mode
    /// change has made stale.
    private func runFill(maxBatches: Int, forceRefresh: Bool) async -> ClipFillOutcome {
        let started = Date()
        let generation = generation
        var outcome = ClipFillOutcome()
        guard let userID else { return outcome }
        guard isCurrent(generation) else { return outcome }
        announceFilling()
        if !followsLoaded {
            outcome.followsFailed = !(await loadFollows(userID: userID))
        }
        guard isCurrent(generation) else { return outcome }
        await refreshLiveIDs(userID: userID)
        guard isCurrent(generation) else { return outcome }
        let window = ClipTapeRules().fetchWindow(for: mode)
        var attempted: Set<String> = []
        while outcome.batches < maxBatches {
            guard isCurrent(generation) else { return outcome }
            let now = Date()
            let order = sweepOrder(window: window, now: now, forceRefresh: forceRefresh)
                .filter { !attempted.contains($0) }
            guard !order.isEmpty else { break }
            attempted.formUnion(order)
            let since = now.addingTimeInterval(-window)
            let answers = await clips(for: order, since: since, until: now)
            guard isCurrent(generation) else { return outcome }
            outcome.batches += 1
            outcome.channels += order.count
            outcome.requests += answers.count
            outcome.failures += answers.filter { !$0.succeeded }.count
            let added = absorb(answers)
            outcome.added += added.count
            let sweptIDs = answers.filter(\.succeeded).map(\.broadcasterID)
            if !added.isEmpty {
                await database.saveClips(added)
            }
            if !sweptIDs.isEmpty {
                await database.recordClipSweep(broadcasterIDs: sweptIDs, since: since)
            }
            guard isCurrent(generation) else { return outcome }
            recordSweeps(sweptIDs, since: since, at: now)
            recompose(now: Date())
            if unseenCount(now: Date()) >= Self.supplyFloor { break }
        }
        guard isCurrent(generation) else { return outcome }
        if outcome.batches > 0 {
            let now = Date()
            await database.pruneClips(olderThan: now.addingTimeInterval(-Self.poolAge), keepingAtMost: Self.poolCap)
            trimPool(now: now)
        }
        guard isCurrent(generation) else { return outcome }
        outcome.elapsedMs = Int(Date().timeIntervalSince(started) * 1000)
        settle(outcome)
        return outcome
    }

    /// Whether the fill that started at `generation` is still the one the room wants: a mode change or
    /// a new sweep bumps the counter and turns every later step of the old fill into a no-op.
    private func isCurrent(_ generation: Int) -> Bool {
        !Task.isCancelled && generation == self.generation
    }

    /// Tells the room a fill has begun, but only when the tape is short enough that it has nothing to
    /// watch in the meantime.
    private func announceFilling() {
        guard unseenCount(now: Date()) < Self.supplyFloor else { return }
        supply = .filling
        guard tape.isEmpty, state != .checking else { return }
        state = .checking
        stateSubject.send(.checking)
    }

    /// Ends a fill: the tape is recomposed from everything fetched, the counts and `hasMore` are made
    /// current, and the room is told what it now has.
    private func settle(_ outcome: ClipFillOutcome) {
        let now = Date()
        lastFillAllFailed = outcome.allRequestsFailed
        var found = false
        if !replaying {
            tape = composeTape(now: now)
            found = sendTape()
        }
        refreshCounts(now: now)
        settleSupply()
        if (found || outcome.added > 0) && hasMore {
            moreSubject.send(tape)
        }
        MidgarLog.info(
            "clips fill \(mode.rawValue): \(outcome.batches) batches, \(outcome.channels) channels, \(outcome.added) clips, \(outcome.elapsedMs) ms, \(pool.count) in the pool, \(unswept) channels left, supply \(supply)",
            category: .playback)
        if outcome.failures > 0 {
            MidgarLog.notice(
                "clips fill: \(outcome.failures) of \(outcome.requests) requests failed", category: .api)
        }
    }

    /// Sets the supply and the room's state from it, so every path that ends a fill says the same
    /// thing about what is left.
    private func settleSupply() {
        supply = resolveSupply()
        state = supply == .failed ? .failed : .ready
        stateSubject.send(state)
    }

    /// The answer to "is there anything to play, and if not, why not". Nothing unseen with channels
    /// still to ask is its own state, not a caught-up room: that combination was the dead end where a
    /// large follow list stopped after four batches and offered a retry.
    private func resolveSupply() -> Supply {
        let now = Date()
        let unseen = unseenCount(now: now)
        guard !pool.isEmpty else { return lastFillAllFailed ? .failed : .noClips }
        guard followsLoaded else { return unseen == 0 ? .failed : .plenty }
        if unseen == 0 {
            return unsweptCount(now: now) > 0 ? .channels : .caughtUp
        }
        return .plenty
    }

    /// Makes everything the room reads about the tape agree with the pool and the order.
    private func refreshCounts(now: Date) {
        let rules = ClipTapeRules()
        newCount = ClipTape.unseenCount(mode: mode, pool: pool, seen: seen, now: now, rules: rules)
        channelCount = Set(tape.map(\.broadcasterID)).count
        unswept = unsweptCount(now: now)
        hasMore = unseenBeyondIssued(now: now, rules: rules) > 0 || unswept > 0
    }

    /// How many clips in the pool this order has not shown yet.
    private func unseenCount(now: Date, rules: ClipTapeRules = ClipTapeRules()) -> Int {
        ClipTape.unseenCount(mode: mode, pool: pool, seen: seen, now: now, rules: rules)
    }

    /// How many unseen clips are left beyond everything the feed has already been handed.
    private func unseenBeyondIssued(now: Date, rules: ClipTapeRules = ClipTapeRules()) -> Int {
        ClipTape.unseenCount(
            mode: mode, pool: pool.filter { !issued.contains($0.id) }, seen: seen, now: now, rules: rules)
    }

    /// How many followed channels this order still has to ask.
    private func unsweptCount(now: Date) -> Int {
        let window = ClipTapeRules().fetchWindow(for: mode)
        return follows.reduce(into: 0) { count, channel in
            if !isCovered(channel.id, window: window, now: now) { count += 1 }
        }
    }

    /// Whether a channel's stored sweep already asked as far back as `window` needs, recently enough
    /// that asking again would only spend a request.
    private func isCovered(_ broadcasterID: String, window: TimeInterval, now: Date) -> Bool {
        guard let since = sweptSince[broadcasterID], let askedAt = swept[broadcasterID] else { return false }
        return since <= now.addingTimeInterval(-window) && askedAt > now.addingTimeInterval(-Self.refreshInterval)
    }

    /// The twenty channels that need asking most for `window`: live ones first, then the longest since
    /// anyone asked, and never one already covered inside the refresh interval. A pull-to-refresh
    /// looks at the channels that waited longest whatever the interval says, because asking on purpose
    /// is the point of the gesture.
    private func sweepOrder(window: TimeInterval, now: Date, forceRefresh: Bool) -> [String] {
        follows
            .map(\.id)
            .filter { forceRefresh || !isCovered($0, window: window, now: now) }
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

    /// The follow list for the session, three pages at most. A failed load leaves the list this
    /// session already had rather than replacing it with nothing, and says so: an offline launch that
    /// cannot read the list has to look like a failure to retry, not like an account that follows
    /// nobody.
    @discardableResult
    private func loadFollows(userID: String) async -> Bool {
        var collected: [FollowedChannel] = []
        var cursor: String?
        var pages = 0
        var succeeded = false
        repeat {
            do {
                let page = try await api.followedChannels(userID: userID, after: cursor, first: Self.followPageSize)
                succeeded = true
                collected.append(contentsOf: page.items)
                cursor = page.cursor
                pages += 1
            } catch {
                break
            }
        } while cursor != nil && pages < Self.followPages
        guard succeeded else { return false }
        follows = collected
        followsLoaded = true
        linksSubject.send(())
        return true
    }

    /// The live channels among the follows, cached in memory so sorting a batch does not cost a
    /// request of its own.
    private func refreshLiveIDs(userID: String) async {
        if let fetched = liveIDsFetchedAt, Date().timeIntervalSince(fetched) < Self.liveCacheInterval { return }
        let page = try? await api.followedStreams(userID: userID, after: nil, first: 100)
        let streams = page?.items ?? []
        let ids = Set(streams.map(\.userID))
        liveStreams = streams.sorted { $0.viewerCount > $1.viewerCount }
        liveIDsFetchedAt = Date()
        guard ids != liveIDs else { return }
        liveIDs = ids
        linksSubject.send(())
    }

    /// Asks five channels at a time for the clips created between `since` and `until`, keeping every
    /// answer, failure included, so a fill can tell "no clips" from "no network".
    private func clips(for broadcasterIDs: [String], since: Date, until: Date) async -> [ClipRequest] {
        let api = self.api
        let pageSize = Self.clipPageSize
        let parallel = Self.sweepParallel
        var answers: [ClipRequest] = []
        for start in stride(from: 0, to: broadcasterIDs.count, by: parallel) {
            guard !Task.isCancelled else { break }
            let chunk = Array(broadcasterIDs[start..<min(start + parallel, broadcasterIDs.count)])
            let pages = await withTaskGroup(of: ClipRequest.self) { group in
                for id in chunk {
                    group.addTask {
                        do {
                            let page = try await api.clips(
                                broadcasterID: id, after: nil, first: pageSize, since: since, until: until)
                            return ClipRequest(broadcasterID: id, clips: page.items, succeeded: true)
                        } catch {
                            return ClipRequest(broadcasterID: id, clips: [], succeeded: false)
                        }
                    }
                }
                var collected: [ClipRequest] = []
                for await answer in group {
                    collected.append(answer)
                }
                return collected
            }
            answers.append(contentsOf: pages)
        }
        return answers
    }

    /// Adds everything the pool does not already hold, returning only what arrived so a fill can
    /// persist exactly that.
    private func absorb(_ answers: [ClipRequest]) -> [Clip] {
        var known = Set(pool.map(\.id))
        var added: [Clip] = []
        for answer in answers where answer.succeeded {
            for clip in answer.clips where known.insert(clip.id).inserted {
                pool.append(clip)
                added.append(clip)
            }
        }
        return added
    }

    /// Notes when a channel was asked and how far back, keeping the deepest reach it has ever had: a
    /// narrow sweep of a channel already covered for a wider order must not make that order ask again.
    private func recordSweeps(_ broadcasterIDs: [String], since: Date, at when: Date) {
        for id in broadcasterIDs {
            swept[id] = when
            sweptSince[id] = min(sweptSince[id] ?? .distantFuture, since)
        }
    }

    /// Keeps the in-memory pool inside the same age and size bounds as the store.
    private func trimPool(now: Date) {
        pool.removeAll { $0.createdAt < now.addingTimeInterval(-Self.poolAge) }
        guard pool.count > Self.poolCap else { return }
        pool = Array(pool.sorted { $0.createdAt > $1.createdAt }.prefix(Self.poolCap))
    }

    private func composeTape(now: Date) -> [Clip] {
        ClipTape.compose(
            mode: mode, pool: pool, seen: seen, recent: recent, now: now, limit: Self.tapeLimit,
            rules: ClipTapeRules())
    }

    /// Up to twenty clips from the whole pool that nobody has seen and the feed does not already hold.
    private func composePage(now: Date) -> [Clip] {
        ClipTape.compose(
            mode: mode, pool: pool.filter { !issued.contains($0.id) }, seen: seen, recent: recent,
            now: now, limit: Self.pageSize, rules: ClipTapeRules())
    }

    /// Rebuilds the tape between the batches of a fill without telling the room: a fill changes what
    /// could be composed without changing what is playing.
    private func recompose(now: Date) {
        tape = composeTape(now: now)
        refreshCounts(now: now)
    }

    /// Announces the tape when it or the order actually changed. A fill that adds clips nobody has
    /// reached yet must not rebuild a feed that is mid-tape.
    @discardableResult
    private func sendTape(force: Bool = false) -> Bool {
        let ids = tape.map(\.id)
        let changed = publishedMode != mode || publishedTapeIDs != ids
        publishedMode = mode
        publishedTapeIDs = ids
        guard force || changed else { return false }
        tapeSubject.send(tape)
        return true
    }
}
