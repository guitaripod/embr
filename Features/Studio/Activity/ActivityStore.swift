import Combine
import Foundation
import EmbrCore
import MidgarCore

/// A channel's activity on this device: every follow, sub, gift, cheer, raid, redemption and donation Studio has seen
/// for it in the last sixty days, the streams they happened in, and which ones the streamer has thanked. Helix gives
/// the follows back to the same horizon even from before Studio was opened, so a first visit is never empty. Nothing
/// leaves the device, and signing out wipes it with the rest of the account's data.
@MainActor
final class ActivityStore {
    static let horizon: TimeInterval = 60 * 86_400
    private static let backfillPages = 10
    private static var backfilled = Set<String>()

    let changes = PassthroughSubject<Void, Never>()
    let channelID: String
    let isSample: Bool
    /// Oldest first.
    private(set) var entries: [ActivityEntry] = []
    private(set) var streams: [ActivityStream] = []
    private(set) var isLoaded = false
    private(set) var isBackfilling = false
    private var ids = Set<String>()
    private var liveThisRun = Set<Date>()
    private let database: DatabaseManager?
    private var lastWrite: Task<Void, Never>?
    private let now: () -> Date

    init(channelID: String, database: DatabaseManager? = .shared, now: @escaping () -> Date = Date.init) {
        self.channelID = channelID
        self.database = database
        self.now = now
        isSample = database == nil
    }

    /// The sample stream's page: two earlier streams, a few days of follows between them and tonight so far, kept in
    /// memory only.
    static func sample(now: Date = Date()) -> ActivityStore {
        let store = ActivityStore(channelID: StudioSample.channel.id, database: nil)
        let history = StudioSample.activityHistory(now: now)
        store.streams = history.streams
        store.entries = history.entries.sorted { $0.at < $1.at }
        store.ids = Set(store.entries.map(\.id))
        store.isLoaded = true
        return store
    }

    /// Reads what the device kept, after dropping anything past the horizon.
    func load() async {
        guard let database, !isLoaded else { return }
        let since = now().addingTimeInterval(-Self.horizon)
        await database.pruneActivity(olderThan: since)
        let kept = await database.activity(channelID: channelID, since: since)
        let early = entries
        entries = kept.entries
        ids = Set(entries.map(\.id))
        for entry in early where ids.insert(entry.id).inserted { insertSorted(entry) }
        let seenThisRun = streams
        streams = (kept.streams.filter { kept in !seenThisRun.contains { $0.startedAt == kept.startedAt } } + seenThisRun)
            .sorted { $0.startedAt < $1.startedAt }
        isLoaded = true
        MidgarLog.info("Activity loaded \(entries.count) entries over \(streams.count) streams", category: .studio)
        changes.send()
    }

    func apply(_ signal: StudioActivitySignal) {
        switch signal {
        case .entry(let entry): record(entry)
        case .streamBegan(let startedAt): streamBegan(at: startedAt)
        case .streamEnded(let endedAt): streamEnded(at: endedAt)
        }
    }

    func record(_ entry: ActivityEntry) {
        guard entry.channelID == channelID, ids.insert(entry.id).inserted else { return }
        insertSorted(entry)
        persist { await $0.addActivity([entry]) }
        changes.send()
    }

    /// Asks Helix for the channel's follows back to the horizon, once a launch, so the page shows follows from days
    /// Studio was closed.
    func backfillFollowers(api: StudioAPI) async {
        guard !isSample, !Self.backfilled.contains(channelID) else { return }
        Self.backfilled.insert(channelID)
        isBackfilling = true
        changes.send()
        defer {
            isBackfilling = false
            changes.send()
        }
        let horizon = now().addingTimeInterval(-Self.horizon)
        var cursor: String?
        var added: [ActivityEntry] = []
        for _ in 0..<Self.backfillPages {
            guard let page = try? await api.followersPage(broadcasterID: channelID, after: cursor) else { break }
            for follow in page.recent where follow.followedAt >= horizon {
                guard let entry = ActivityEntry(event: .follow(follow), channelID: channelID, at: follow.followedAt),
                      ids.insert(entry.id).inserted else { continue }
                insertSorted(entry)
                added.append(entry)
            }
            cursor = page.cursor
            let oldest = page.recent.map(\.followedAt).min() ?? .distantPast
            if cursor == nil || oldest < horizon { break }
        }
        if let database, !added.isEmpty { await database.addActivity(added) }
        MidgarLog.info("Activity backfilled \(added.count) follows", category: .studio)
    }

    func setThanked(_ thankedIDs: [String], _ thanked: Bool) {
        let wanted = Set(thankedIDs)
        var changed: [String] = []
        for index in entries.indices where wanted.contains(entries[index].id) && entries[index].thanked != thanked {
            entries[index].thanked = thanked
            changed.append(entries[index].id)
        }
        guard !changed.isEmpty else { return }
        let channelID = channelID, ids = changed
        persist { await $0.setActivityThanked(channelID: channelID, ids: ids, thanked: thanked) }
        changes.send()
    }

    func person(_ userID: String) -> ActivityPerson? {
        ActivityPerson(userID: userID, entries: entries, streams: streams)
    }

    var toThank: Int {
        entries.reduce(0) { $0 + ($1.needsThanks ? 1 : 0) }
    }

    private func streamBegan(at startedAt: Date) {
        liveThisRun.insert(startedAt)
        if let index = streams.firstIndex(where: { abs($0.startedAt.timeIntervalSince(startedAt)) < 5 }) {
            guard streams[index].endedAt != nil else { return }
            streams[index].endedAt = nil
            save(streams[index])
            changes.send()
            return
        }
        for index in streams.indices where streams[index].endedAt == nil {
            streams[index].endedAt = endOfForgotten(streams[index], before: startedAt)
            save(streams[index])
        }
        let stream = ActivityStream(startedAt: startedAt)
        streams.append(stream)
        streams.sort { $0.startedAt < $1.startedAt }
        save(stream)
        changes.send()
    }

    /// Ends every open stream: at `endedAt` for one seen live in this run, and at its last activity for one left open
    /// by a run that ended mid-stream.
    private func streamEnded(at endedAt: Date) {
        var changed = false
        for index in streams.indices where streams[index].endedAt == nil {
            let stream = streams[index]
            streams[index].endedAt = liveThisRun.contains(stream.startedAt) ? endedAt : endOfForgotten(stream, before: endedAt)
            save(streams[index])
            changed = true
        }
        if changed { changes.send() }
    }

    /// When a stream nobody saw end probably ended: at its last kept activity, or an hour in when it has none.
    private func endOfForgotten(_ stream: ActivityStream, before limit: Date) -> Date {
        let last = entries.last { $0.at >= stream.startedAt && $0.at <= limit }?.at
        return min(last ?? stream.startedAt.addingTimeInterval(3_600), limit)
    }

    private func save(_ stream: ActivityStream) {
        let channelID = channelID
        persist { await $0.saveActivityStream(channelID: channelID, stream: stream) }
    }

    /// Runs each write after the one before it, so a thank-you never reaches the database ahead of its entry.
    private func persist(_ work: @escaping @Sendable (DatabaseManager) async -> Void) {
        guard let database else { return }
        let previous = lastWrite
        lastWrite = Task {
            await previous?.value
            await work(database)
        }
    }

    private func insertSorted(_ entry: ActivityEntry) {
        let index = entries.lastIndex { $0.at <= entry.at }.map { $0 + 1 } ?? 0
        entries.insert(entry, at: index)
    }
}

extension StudioSample {
    /// Founding Members among the sample's people, drawn as the directory would draw real ones.
    static let members: [String: SupporterDirectory.Look] = [
        "sample-copperlark": SupporterDirectory.Look(badge: SupporterAccent.gold.badge, color: .gold, nameStyle: .glow, number: 12),
        "sample-fernwick": SupporterDirectory.Look(badge: SupporterAccent.mint.badge, color: .mint, nameStyle: .color, number: 47),
    ]

    /// Two earlier streams, the days between them and tonight's first two hours, for the sample's activity page.
    static func activityHistory(now: Date) -> (entries: [ActivityEntry], streams: [ActivityStream]) {
        let channel = channel.id
        let tonight = now.addingTimeInterval(-(2 * 3600 + 14 * 60))
        let thursday = now.addingTimeInterval(-2 * 86_400 - 3 * 3600)
        let monday = now.addingTimeInterval(-5 * 86_400 - 2 * 3600)
        let streams = [
            ActivityStream(startedAt: monday, endedAt: monday.addingTimeInterval(2.5 * 3600)),
            ActivityStream(startedAt: thursday, endedAt: thursday.addingTimeInterval(3 * 3600 + 27 * 60)),
            ActivityStream(startedAt: tonight),
        ]
        var entries: [ActivityEntry] = []
        var serial = 0
        func add(_ kind: ActivityEntry.Kind, _ user: String, _ start: Date, _ minutes: Double, amount: Int = 0, tier: Int = 0, prime: Bool = false, message: String = "", detail: String = "", currency: String = "", decimals: Int = 0, thanked: Bool = false) {
            serial += 1
            entries.append(ActivityEntry(
                id: "sample-activity-\(serial)", channelID: channel, kind: kind, at: start.addingTimeInterval(minutes * 60),
                userID: "sample-\(user)", userName: user, userLogin: user, amount: amount, tier: tier, isPrime: prime,
                message: message, detail: detail, currency: currency, decimals: decimals, thanked: thanked
            ))
        }
        add(.follow, "fernwick", monday, -1_440 * 40)
        add(.subscription, "fernwick", monday, 12, tier: 1, message: "the lighthouse series is my favourite", thanked: true)
        add(.cheer, "quillandmoss", monday, 25, amount: 300, message: "Cheer300 for more teal", thanked: true)
        add(.follow, "pebblecat", monday, 31)
        add(.follow, "driftwooddan", monday, 31.5)
        add(.follow, "kitebright", monday, 32)
        add(.follow, "lumen_owl", monday, 32.4)
        add(.redemption, "pebblecat", monday, 44, amount: 2_000, message: "burnt sienna", detail: "Pick the next colour")
        add(.giftBomb, "copperlark", monday, 70, amount: 5, tier: 1, thanked: true)
        add(.raid, "nightjar", monday, 140, amount: 86, thanked: true)
        add(.follow, "saltmarsh", monday, 1_440 + 300)
        add(.follow, "brambleberry", monday, 1_440 * 2 + 600)
        add(.follow, "inkwellow", monday, 1_440 * 2 + 610)
        add(.resubscription, "lumen_owl", thursday, 8, amount: 3, tier: 1, message: "three months of calm Thursdays", thanked: true)
        add(.cheer, "copperlark", thursday, 40, amount: 1_000, message: "Cheer1000 the harbour at dusk", thanked: true)
        add(.subscription, "copperlark", thursday, 42, tier: 3, thanked: true)
        add(.follow, "harborlight", thursday, 61)
        add(.subscription, "harborlight", thursday, 66, tier: 1, prime: true)
        add(.cheer, "harborlight", thursday, 70, amount: 100, message: "Cheer100 first sub here!")
        add(.giftedSub, "tidepoolsam", thursday, 95, tier: 1, detail: "mintleaf_", thanked: true)
        add(.redemption, "fernwick", thursday, 120, amount: 500, detail: "Hydrate!")
        add(.charity, "kitebright", thursday, 150, amount: 2_500, detail: "Ocean Conservancy", currency: "USD", decimals: 2)
        add(.raid, "willowmere", thursday, 200, amount: 41)
        add(.follow, "starlingrun", thursday, 202)
        add(.follow, "mossbadger", thursday, 202.5)
        add(.follow, "pinecone_pat", thursday, 203)
        add(.follow, "hollowreed", tonight, 6)
        add(.resubscription, "fernwick", tonight, 18, amount: 14, tier: 1, message: "still the comfiest stream")
        add(.cheer, "fernwick", tonight, 22, amount: 250, message: "Cheer250 for the foam on the rocks")
        add(.giftBomb, "copperlark", tonight, 47, amount: 10, tier: 1)
        add(.follow, "tidepool_tom", tonight, 58)
        add(.follow, "ashgrove", tonight, 58.4)
        add(.follow, "quietfjord", tonight, 58.7)
        add(.follow, "lanternfish", tonight, 59.2)
        add(.follow, "sorrelpine", tonight, 59.5)
        add(.redemption, "pebblecat", tonight, 72, amount: 2_000, message: "teal", detail: "Pick the next colour")
        add(.cheer, "quillandmoss", tonight, 90, amount: 500, message: "Cheer500 for the lighthouse fund")
        add(.raid, "nightjar", tonight, 112, amount: 312)
        add(.subscription, "kitebright", tonight, 125, tier: 1, prime: true)
        return (entries, streams)
    }
}
