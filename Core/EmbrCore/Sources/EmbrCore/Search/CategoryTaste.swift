import Foundation

/// The categories a viewer watches, each weighed by how much and how lately: every visit to a stream adds to its
/// category, a stream watched for minutes adds more, and the weight halves every two weeks, so last month's phase
/// gives way to this week's. Kept on the device only.
public nonisolated struct CategoryTaste: Codable, Sendable, Equatable {
    public nonisolated struct Entry: Codable, Sendable, Equatable {
        public let id: String
        public var name: String
        public var boxArtURLTemplate: String
        public var weight: Double
        public var updatedAt: Date
    }

    public static let halfLife: TimeInterval = 14 * 24 * 60 * 60
    public static let limit = 40

    /// What a visit to a stream adds, and what staying to watch it adds on top.
    public static let visitWeight = 1.0
    public static let watchWeight = 2.0

    public private(set) var entries: [Entry]
    /// Categories the viewer asked to see less of: never suggested again until they watch one on their own.
    public private(set) var muted: Set<String>

    public init(entries: [Entry] = [], muted: Set<String> = []) {
        self.entries = entries
        self.muted = muted
    }

    private enum CodingKeys: String, CodingKey {
        case entries
        case muted
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        entries = try container.decodeIfPresent([Entry].self, forKey: .entries) ?? []
        muted = try container.decodeIfPresent(Set<String>.self, forKey: .muted) ?? []
    }

    public mutating func note(id: String, name: String, boxArtURLTemplate: String = "", weight: Double, at now: Date = Date()) {
        guard !id.isEmpty, !name.isEmpty, weight > 0 else { return }
        if muted.contains(id) {
            guard weight >= Self.watchWeight else { return }
            muted.remove(id)
        }
        if let index = entries.firstIndex(where: { $0.id == id }) {
            var entry = entries[index]
            entry.weight = Self.decayed(entry.weight, from: entry.updatedAt, to: now) + weight
            entry.updatedAt = now
            entry.name = name
            if !boxArtURLTemplate.isEmpty { entry.boxArtURLTemplate = boxArtURLTemplate }
            entries[index] = entry
        } else {
            entries.append(Entry(id: id, name: name, boxArtURLTemplate: boxArtURLTemplate, weight: weight, updatedAt: now))
        }
        prune(at: now)
    }

    /// Fills in box art learned elsewhere for categories noted without it.
    public mutating func learnArt(_ categories: [GameCategory]) {
        for category in categories where !category.boxArtURLTemplate.isEmpty {
            guard let index = entries.firstIndex(where: { $0.id == category.id }) else { continue }
            entries[index].boxArtURLTemplate = category.boxArtURLTemplate
        }
    }

    /// Forgets a category and keeps it out of suggestions, the viewer's own live channels included, until they stay
    /// to watch a stream in it.
    public mutating func mute(id: String) {
        entries.removeAll { $0.id == id }
        muted.insert(id)
    }

    /// Every category with its weight now, strongest first.
    public func ranked(at now: Date = Date()) -> [WeightedCategory] {
        var result: [WeightedCategory] = []
        for entry in entries {
            let weight = Self.decayed(entry.weight, from: entry.updatedAt, to: now)
            guard weight > 0.05 else { continue }
            let category = GameCategory(id: entry.id, name: entry.name, boxArtURLTemplate: entry.boxArtURLTemplate)
            result.append(WeightedCategory(category: category, weight: weight))
        }
        return result.sorted(by: WeightedCategory.strongerFirst)
    }

    /// The ranked categories blended with the ones the viewer's own live channels are streaming now, which stand in
    /// for a history on a new install and keep a long one current. Weights are scaled so the strongest is 1.
    public func blended(with liveFromOwnChannels: [LiveStream], at now: Date = Date()) -> [WeightedCategory] {
        var weights: [String: WeightedCategory] = [:]
        for item in ranked(at: now) {
            weights[item.category.id] = item
        }
        for stream in liveFromOwnChannels where !stream.gameID.isEmpty && !stream.gameName.isEmpty && !muted.contains(stream.gameID) {
            let fallback = WeightedCategory(category: GameCategory(id: stream.gameID, name: stream.gameName, boxArtURLTemplate: ""), weight: 0)
            let current = weights[stream.gameID] ?? fallback
            weights[stream.gameID] = WeightedCategory(category: current.category, weight: current.weight + 0.5)
        }
        let strongest = max(weights.values.map(\.weight).max() ?? 1, 0.0001)
        return weights.values
            .map { WeightedCategory(category: $0.category, weight: $0.weight / strongest) }
            .sorted(by: WeightedCategory.strongerFirst)
    }

    static func decayed(_ weight: Double, from then: Date, to now: Date) -> Double {
        let age = max(0, now.timeIntervalSince(then))
        return weight * pow(0.5, age / halfLife)
    }

    private mutating func prune(at now: Date) {
        guard entries.count > Self.limit else { return }
        entries = Array(entries
            .sorted { Self.decayed($0.weight, from: $0.updatedAt, to: now) > Self.decayed($1.weight, from: $1.updatedAt, to: now) }
            .prefix(Self.limit))
    }
}

/// A category with how strongly the viewer leans to it.
public nonisolated struct WeightedCategory: Sendable, Equatable {
    public let category: GameCategory
    public let weight: Double

    public init(category: GameCategory, weight: Double) {
        self.category = category
        self.weight = weight
    }

    static func strongerFirst(_ lhs: WeightedCategory, _ rhs: WeightedCategory) -> Bool {
        lhs.weight != rhs.weight ? lhs.weight > rhs.weight : lhs.category.name < rhs.category.name
    }
}
