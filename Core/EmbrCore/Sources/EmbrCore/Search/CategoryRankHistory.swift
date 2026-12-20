import Foundation

/// A category climbing Twitch's top categories, and how far.
public nonisolated struct RisingCategory: Sendable, Equatable, Hashable, Identifiable {
    public let category: GameCategory
    public let rank: Int
    /// Places gained since the baseline; nil when the category was not in the top list then.
    public let climb: Int?

    public var id: String { category.id }

    public init(category: GameCategory, rank: Int, climb: Int?) {
        self.category = category
        self.rank = rank
        self.climb = climb
    }
}

/// Twitch's top categories as this device saw them over the last two days, a few hours apart, so a category moving
/// up the list today shows as rising against where it stood half a day or more ago. Twitch publishes no trend of its
/// own; the rank list is free to read and an hour-scale climb is what people mean by "blowing up".
public nonisolated struct CategoryRankHistory: Codable, Sendable, Equatable {
    public nonisolated struct Snapshot: Codable, Sendable, Equatable {
        public let takenAt: Date
        public let ranks: [String: Int]
    }

    public static let spacing: TimeInterval = 2 * 60 * 60
    public static let keepFor: TimeInterval = 72 * 60 * 60
    public static let preferredAge: TimeInterval = 12 * 60 * 60
    public static let minimumAge: TimeInterval = 3 * 60 * 60

    public private(set) var snapshots: [Snapshot]

    public init(snapshots: [Snapshot] = []) {
        self.snapshots = snapshots
    }

    /// Keeps the list as it stands now when the last one kept is at least `spacing` old.
    public mutating func record(_ top: [GameCategory], at now: Date = Date()) {
        guard top.count >= 20 else { return }
        snapshots.removeAll { now.timeIntervalSince($0.takenAt) > Self.keepFor || $0.takenAt > now }
        if let last = snapshots.last, now.timeIntervalSince(last.takenAt) < Self.spacing { return }
        var ranks: [String: Int] = [:]
        for (index, category) in top.enumerated() where ranks[category.id] == nil {
            ranks[category.id] = index + 1
        }
        snapshots.append(Snapshot(takenAt: now, ranks: ranks))
    }

    /// The snapshot to compare against: the one nearest twelve hours old, and none younger than three.
    public func baseline(at now: Date = Date()) -> Snapshot? {
        snapshots
            .filter { now.timeIntervalSince($0.takenAt) >= Self.minimumAge }
            .min { abs(now.timeIntervalSince($0.takenAt) - Self.preferredAge) < abs(now.timeIntervalSince($1.takenAt) - Self.preferredAge) }
    }

    /// The categories that climbed furthest against the baseline relative to where they stood (from 40th to 20th
    /// counts for more than from 90th to 70th), and those new to the list, inside its top 60, best first.
    public func rising(in top: [GameCategory], at now: Date = Date(), limit: Int = 12) -> [RisingCategory] {
        guard let baseline = baseline(at: now) else { return [] }
        let floor = baseline.ranks.count + 1
        var scored: [(rising: RisingCategory, score: Double)] = []
        var seen = Set<String>()
        for (index, category) in top.prefix(60).enumerated() where seen.insert(category.id).inserted {
            let rank = index + 1
            let before = baseline.ranks[category.id]
            let from = before ?? floor
            let climb = from - rank
            guard climb >= max(3, from / 5) else { continue }
            let score = log(Double(from)) - log(Double(rank))
            scored.append((RisingCategory(category: category, rank: rank, climb: before == nil ? nil : climb), score))
        }
        return scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.rising.rank < $1.rising.rank }
            .prefix(limit)
            .map(\.rising)
    }
}
