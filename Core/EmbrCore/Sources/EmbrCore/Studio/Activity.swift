import Foundation

/// One thing that happened on the streamer's channel, as the activity page keeps it: a follow, a subscription, a gift,
/// bits, a raid, a redemption or a donation. Kept on the device for the channel's owner only, so the page can show
/// streams past, not just the alerts of the last few minutes.
public struct ActivityEntry: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case follow
        case subscription
        case resubscription
        case giftedSub
        case giftBomb
        case cheer
        case powerUp
        case raid
        case redemption
        case charity
    }

    public let id: String
    public let channelID: String
    public let kind: Kind
    public let at: Date
    /// Nil for an anonymous gifter or cheerer.
    public let userID: String?
    public let userName: String
    public let userLogin: String?
    /// What the moment is worth in its own unit: bits, gifts, raiders, months, points or a donation's minor units.
    public let amount: Int
    /// The subscription tier, 1 to 3, or 0 where there is none.
    public let tier: Int
    public let isPrime: Bool
    /// What the person wrote: a sub or cheer message, or a redemption's input.
    public let message: String
    /// What the moment was about: a reward's title, a gift's recipient, a charity or a Power-up.
    public let detail: String
    public let currency: String
    public let decimals: Int
    public var thanked: Bool

    public init(
        id: String, channelID: String, kind: Kind, at: Date, userID: String?, userName: String, userLogin: String? = nil,
        amount: Int = 0, tier: Int = 0, isPrime: Bool = false, message: String = "", detail: String = "",
        currency: String = "", decimals: Int = 0, thanked: Bool = false
    ) {
        self.id = id
        self.channelID = channelID
        self.kind = kind
        self.at = at
        self.userID = userID.flatMap { $0.isEmpty ? nil : $0 }
        self.userName = userName
        self.userLogin = userLogin
        self.amount = amount
        self.tier = tier
        self.isPrime = isPrime
        self.message = message
        self.detail = detail
        self.currency = currency
        self.decimals = decimals
        self.thanked = thanked
    }

    /// The entry an alert becomes, or nil for events that are not activity (stream state, polls, hype trains).
    public init?(event: StudioEvent, channelID: String, at: Date) {
        let id = AlertQueue.identity(of: event, at: at)
        switch event {
        case .follow(let follow):
            self.init(id: "\(id)-\(Int(follow.followedAt.timeIntervalSince1970))", channelID: channelID, kind: .follow, at: follow.followedAt, userID: follow.userID, userName: follow.userName, userLogin: follow.userLogin)
        case .subscription(let sub):
            let kind: Kind
            var amount = 1
            var detail = ""
            switch sub.kind {
            case .new, .giftUpgrade, .primeUpgrade: kind = .subscription
            case .resub(let months):
                kind = .resubscription
                amount = months
            case .gift(let recipient):
                kind = .giftedSub
                detail = recipient
            case .payItForward: kind = .giftedSub
            }
            self.init(id: id, channelID: channelID, kind: kind, at: at, userID: sub.userID, userName: sub.userName, amount: amount, tier: sub.tier.number, isPrime: sub.isPrime, message: sub.message, detail: detail)
        case .giftBomb(let bomb):
            self.init(id: id, channelID: channelID, kind: .giftBomb, at: at, userID: bomb.gifterID, userName: bomb.gifterName ?? "", amount: bomb.count, tier: bomb.tier.number)
        case .cheer(let cheer):
            self.init(id: id, channelID: channelID, kind: .cheer, at: at, userID: cheer.userID, userName: cheer.userName ?? "", amount: cheer.bits, message: cheer.message)
        case .powerUp(let power):
            self.init(id: id, channelID: channelID, kind: .powerUp, at: at, userID: power.userID, userName: power.userName, amount: power.bits, detail: power.title)
        case .raid(let raid):
            self.init(id: id, channelID: channelID, kind: .raid, at: at, userID: raid.raiderID, userName: raid.raiderName, userLogin: raid.raiderLogin, amount: raid.viewers)
        case .redemption(let redemption):
            self.init(id: id, channelID: channelID, kind: .redemption, at: at, userID: redemption.userID, userName: redemption.userName, amount: redemption.cost, message: redemption.input, detail: redemption.rewardTitle)
        case .charity(let charity):
            self.init(id: id, channelID: channelID, kind: .charity, at: at, userID: charity.userID, userName: charity.userName, amount: charity.minorUnits, detail: charity.charityName, currency: charity.currency, decimals: charity.decimalPlaces)
        default:
            return nil
        }
    }

    /// Whether the moment is someone giving something, which a streamer thanks on stream. Follows and redemptions are
    /// not: a busy channel gets too many to thank one by one.
    public var isSupport: Bool {
        switch kind {
        case .follow, .redemption: false
        default: true
        }
    }

    /// Whether the streamer still has to thank it.
    public var needsThanks: Bool { isSupport && !thanked }

    /// A donation in its currency, from the minor units Twitch sends.
    public var donation: Decimal {
        var value = Decimal(amount)
        for _ in 0..<max(decimals, 0) { value /= 10 }
        return value
    }

    /// Roughly what the moment is worth in bits, for ranking a channel's supporters: a Tier 1 subscription is 500
    /// bits' worth to the streamer, Tier 2 twice and Tier 3 five times that, and a raider counts like a bit.
    public var weight: Int {
        let subValue = [0, 500, 1_000, 2_500][min(max(tier, 0), 3)]
        switch kind {
        case .follow: return 10
        case .subscription, .resubscription, .giftedSub: return max(subValue, 500)
        case .giftBomb: return max(subValue, 500) * amount
        case .cheer, .powerUp: return amount
        case .raid: return amount
        case .redemption: return 1
        case .charity: return NSDecimalNumber(decimal: donation).intValue * 100
        }
    }
}

/// One stream as the activity page knows it: when it started and, once it has, when it ended.
public struct ActivityStream: Codable, Sendable, Equatable, Hashable {
    public let startedAt: Date
    public var endedAt: Date?

    public init(startedAt: Date, endedAt: Date? = nil) {
        self.startedAt = startedAt
        self.endedAt = endedAt
    }
}

/// Which moments the page shows.
public enum ActivityFilter: String, CaseIterable, Sendable {
    case all
    case toThank
    case follows
    case subs
    case gifts
    case bits
    case raids
    case points

    public func admits(_ entry: ActivityEntry) -> Bool {
        switch self {
        case .all: true
        case .toThank: entry.needsThanks
        case .follows: entry.kind == .follow
        case .subs: entry.kind == .subscription || entry.kind == .resubscription
        case .gifts: entry.kind == .giftedSub || entry.kind == .giftBomb
        case .bits: entry.kind == .cheer || entry.kind == .powerUp
        case .raids: entry.kind == .raid
        case .points: entry.kind == .redemption
        }
    }
}

/// What a stretch of activity adds up to.
public struct ActivityTotals: Sendable, Equatable {
    public var follows = 0
    public var subs = 0
    public var gifted = 0
    public var bits = 0
    public var raids = 0
    public var raiders = 0
    public var redemptions = 0
    public var toThank = 0

    public init() {}

    public init<S: Sequence>(_ entries: S) where S.Element == ActivityEntry {
        for entry in entries { add(entry) }
    }

    public mutating func add(_ entry: ActivityEntry) {
        switch entry.kind {
        case .follow: follows += 1
        case .subscription, .resubscription: subs += 1
        case .giftedSub: gifted += 1
        case .giftBomb: gifted += entry.amount
        case .cheer, .powerUp: bits += entry.amount
        case .raid:
            raids += 1
            raiders += entry.amount
        case .redemption: redemptions += 1
        case .charity: break
        }
        if entry.needsThanks { toThank += 1 }
    }

    public var isEmpty: Bool {
        follows == 0 && subs == 0 && gifted == 0 && bits == 0 && raids == 0 && redemptions == 0
    }
}

/// One row of the page: a person's moments close together told as one story ("followed, subscribed, then cheered
/// 500"), or a wave of follows that arrived together.
public struct ActivityMoment: Sendable, Equatable, Identifiable {
    public enum Shape: Sendable, Equatable {
        case person
        case followWave
    }

    public let shape: Shape
    /// Newest first.
    public let entries: [ActivityEntry]

    public init(shape: Shape, entries: [ActivityEntry]) {
        self.shape = shape
        self.entries = entries.sorted { $0.at > $1.at }
    }

    public var id: String { entries.last?.id ?? "" }
    public var at: Date { entries.first?.at ?? .distantPast }
    public var startedAt: Date { entries.last?.at ?? .distantPast }
    public var userID: String? { shape == .person ? entries.first?.userID : nil }
    public var userName: String { entries.first?.userName ?? "" }
    public var needsThanks: Bool { entries.contains { $0.needsThanks } }
    public var isSupport: Bool { entries.contains { $0.isSupport } }
    public var weight: Int { entries.reduce(0) { $0 + $1.weight } }

    /// The entries in the order they happened, for telling the story.
    public var chronological: [ActivityEntry] { entries.reversed() }

    /// The loudest thing in the moment, which picks its icon and color.
    public var lead: ActivityEntry? {
        entries.max { Self.rank($0.kind) < Self.rank($1.kind) || (Self.rank($0.kind) == Self.rank($1.kind) && $0.weight < $1.weight) }
    }

    private static func rank(_ kind: ActivityEntry.Kind) -> Int {
        switch kind {
        case .raid: 9
        case .giftBomb: 8
        case .charity: 7
        case .cheer: 6
        case .giftedSub: 5
        case .resubscription: 4
        case .subscription: 3
        case .powerUp: 2
        case .redemption: 1
        case .follow: 0
        }
    }
}

/// A stretch of the page: one stream, or a day off stream.
public struct ActivitySection: Sendable, Equatable, Identifiable {
    public enum Kind: Sendable, Equatable {
        case live(startedAt: Date)
        case stream(startedAt: Date, endedAt: Date)
        case offStream(day: Date)
    }

    public let kind: Kind
    public let moments: [ActivityMoment]
    public let totals: ActivityTotals

    public init(kind: Kind, moments: [ActivityMoment], totals: ActivityTotals) {
        self.kind = kind
        self.moments = moments
        self.totals = totals
    }

    public var id: String {
        switch kind {
        case .live(let start): "live-\(Int(start.timeIntervalSince1970))"
        case .stream(let start, _): "stream-\(Int(start.timeIntervalSince1970))"
        case .offStream(let day): "day-\(Int(day.timeIntervalSince1970))"
        }
    }

    /// The entries in the section that still need thanks, oldest first.
    public var unthanked: [ActivityEntry] {
        moments.flatMap(\.entries).filter(\.needsThanks).sorted { $0.at < $1.at }
    }
}

/// Everything the page knows about one person on this channel, told from what it kept.
public struct ActivityPerson: Sendable, Equatable {
    public let userID: String
    public let userName: String
    public let userLogin: String?
    /// Newest first.
    public let entries: [ActivityEntry]
    public let followedAt: Date?
    public let firstSeen: Date
    public let lastSeen: Date
    public let subscribedMonths: Int
    public let tier: Int
    public let bits: Int
    public let gifted: Int
    public let raids: Int
    public let biggestRaid: Int
    public let redemptions: Int
    public let streams: Int
    public let weight: Int

    public init?(userID: String, entries: [ActivityEntry], streams: [ActivityStream]) {
        let mine = entries.filter { $0.userID == userID }.sorted { $0.at > $1.at }
        guard let newest = mine.first, let oldest = mine.last else { return nil }
        self.userID = userID
        userName = newest.userName.isEmpty ? (mine.first { !$0.userName.isEmpty }?.userName ?? "") : newest.userName
        userLogin = mine.compactMap(\.userLogin).first
        self.entries = mine
        followedAt = mine.last { $0.kind == .follow }?.at
        firstSeen = oldest.at
        lastSeen = newest.at
        let subs = mine.filter { $0.kind == .subscription || $0.kind == .resubscription }
        subscribedMonths = subs.map { $0.kind == .resubscription ? $0.amount : 1 }.max() ?? 0
        tier = subs.first?.tier ?? 0
        bits = mine.filter { $0.kind == .cheer || $0.kind == .powerUp }.reduce(0) { $0 + $1.amount }
        gifted = mine.reduce(0) { total, entry in
            switch entry.kind {
            case .giftedSub: total + 1
            case .giftBomb: total + entry.amount
            default: total
            }
        }
        let raidEntries = mine.filter { $0.kind == .raid }
        raids = raidEntries.count
        biggestRaid = raidEntries.map(\.amount).max() ?? 0
        redemptions = mine.filter { $0.kind == .redemption }.count
        self.streams = Set(mine.compactMap { ActivityTimeline.stream(containing: $0.at, in: streams) }).count
        weight = mine.reduce(0) { $0 + $1.weight }
    }
}

/// Turns what the page kept into what it shows: sections for each stream and each day off stream, moments in each,
/// and the channel's regulars.
public enum ActivityTimeline {
    /// How long before a stream's start and after its end an event still belongs to it: Twitch's stream.online can
    /// arrive after the first follows, and a raid out lands after the stream has ended.
    public static let streamSlack: TimeInterval = 10 * 60
    /// How far apart one person's moments may be and still be told as one story.
    public static let storyWindow: TimeInterval = 15 * 60
    /// How close together lone follows must arrive to be shown as one wave.
    public static let waveWindow: TimeInterval = 2 * 60
    public static let waveMinimum = 3

    public static func build(
        entries: [ActivityEntry],
        streams: [ActivityStream],
        filter: ActivityFilter = .all,
        query: String = "",
        now: Date,
        calendar: Calendar = .current
    ) -> [ActivitySection] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let shown = entries.filter { entry in
            filter.admits(entry) && (needle.isEmpty || matches(entry, needle))
        }
        var byStream: [ActivityStream: [ActivityEntry]] = [:]
        var byDay: [Date: [ActivityEntry]] = [:]
        for entry in shown {
            if let stream = stream(containing: entry.at, in: streams, now: now) {
                byStream[stream, default: []].append(entry)
            } else {
                byDay[calendar.startOfDay(for: entry.at), default: []].append(entry)
            }
        }
        var sections: [(at: Date, section: ActivitySection)] = []
        for (stream, entries) in byStream {
            let kind: ActivitySection.Kind = stream.endedAt.map { .stream(startedAt: stream.startedAt, endedAt: $0) } ?? .live(startedAt: stream.startedAt)
            sections.append((stream.endedAt ?? now, ActivitySection(kind: kind, moments: moments(entries), totals: ActivityTotals(entries))))
        }
        for (day, entries) in byDay {
            let newest = entries.map(\.at).max() ?? day
            sections.append((newest, ActivitySection(kind: .offStream(day: day), moments: moments(entries), totals: ActivityTotals(entries))))
        }
        if filter == .all, needle.isEmpty, let live = streams.first(where: { $0.endedAt == nil }), byStream[live] == nil {
            sections.append((now, ActivitySection(kind: .live(startedAt: live.startedAt), moments: [], totals: ActivityTotals())))
        }
        return sections.sorted { lhs, rhs in
            if case .live = lhs.section.kind { return true }
            if case .live = rhs.section.kind { return false }
            return lhs.at > rhs.at
        }.map(\.section)
    }

    /// The stream an event belongs to, with `streamSlack` either side; an open stream runs until now.
    public static func stream(containing date: Date, in streams: [ActivityStream], now: Date = .distantFuture) -> ActivityStream? {
        streams
            .filter { stream in
                date >= stream.startedAt.addingTimeInterval(-streamSlack)
                    && date <= (stream.endedAt ?? now).addingTimeInterval(streamSlack)
            }
            .max { $0.startedAt < $1.startedAt }
    }

    /// One section's moments, newest first: each person's entries within `storyWindow` of each other become one story,
    /// and runs of lone follows that arrived within `waveWindow` of each other become a wave.
    public static func moments(_ entries: [ActivityEntry]) -> [ActivityMoment] {
        var stories: [[ActivityEntry]] = []
        var open: [String: Int] = [:]
        for entry in entries.sorted(by: { $0.at < $1.at }) {
            let key = entry.userID ?? ""
            if !key.isEmpty, let index = open[key], let last = stories[index].last, entry.at.timeIntervalSince(last.at) <= storyWindow {
                stories[index].append(entry)
                continue
            }
            stories.append([entry])
            if !key.isEmpty { open[key] = stories.count - 1 }
        }
        let people = stories
            .map { ActivityMoment(shape: .person, entries: $0) }
            .sorted { $0.at > $1.at }
        var result: [ActivityMoment] = []
        var run: [ActivityMoment] = []
        func flush() {
            if run.count >= waveMinimum {
                result.append(ActivityMoment(shape: .followWave, entries: run.flatMap(\.entries)))
            } else {
                result.append(contentsOf: run)
            }
            run = []
        }
        for moment in people {
            let loneFollow = moment.entries.count == 1 && moment.entries[0].kind == .follow
            if loneFollow, let previous = run.last, previous.at.timeIntervalSince(moment.at) <= waveWindow {
                run.append(moment)
                continue
            }
            flush()
            if loneFollow { run = [moment] } else { result.append(moment) }
        }
        flush()
        return result
    }

    /// The people who gave the most since `since`, biggest first.
    public static func regulars(entries: [ActivityEntry], streams: [ActivityStream], since: Date, limit: Int = 8) -> [ActivityPerson] {
        let recent = entries.filter { $0.at >= since && $0.isSupport }
        let ids = Set(recent.compactMap(\.userID))
        let ranked = ids.compactMap { id -> (ActivityPerson, Int)? in
            guard let person = ActivityPerson(userID: id, entries: entries, streams: streams) else { return nil }
            let recentWeight = recent.filter { $0.userID == id }.reduce(0) { $0 + $1.weight }
            return (person, recentWeight)
        }
        return ranked
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.userName.lowercased() < $1.0.userName.lowercased() }
            .prefix(limit)
            .map(\.0)
    }

    private static func matches(_ entry: ActivityEntry, _ needle: String) -> Bool {
        entry.userName.lowercased().contains(needle)
            || (entry.userLogin?.lowercased().contains(needle) ?? false)
            || entry.message.lowercased().contains(needle)
            || entry.detail.lowercased().contains(needle)
    }
}
