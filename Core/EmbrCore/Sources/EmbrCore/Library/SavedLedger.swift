import Foundation

/// What a person keeps in their Library (saved clips, videos to watch later) as it travels between their devices in
/// iCloud key-value storage. Only ids and times travel: each device looks a missing clip or video up on Twitch, so
/// thousands fit in the 1 MB a key may hold. A save and a removal both carry when they happened and the later one wins
/// per id, a tie going to the removal, so two devices that changed the Library while apart agree after one merge
/// whichever merges first.
public nonisolated struct SavedLedger: Codable, Sendable, Equatable {
    public private(set) var saved: [String: Date]
    public private(set) var removals: [String: Date]

    /// How long a removal is remembered. A device offline for longer than this could bring a removed item back.
    public static let removalMemory: TimeInterval = 180 * 86_400

    /// The most a ledger may weigh in iCloud: a key holds 1 MB, and the Library's two ledgers share the store with
    /// the favorites.
    public static let cloudBudget = 400_000

    public init(saved: [String: Date] = [:], removals: [String: Date] = [:]) {
        self.saved = saved
        self.removals = removals
        dropSuperseded()
    }

    /// The saved ids, newest first.
    public var ids: [String] {
        saved.sorted { lhs, rhs in lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value }.map(\.key)
    }

    public func contains(_ id: String) -> Bool {
        saved[id] != nil
    }

    public mutating func save(_ id: String, at date: Date) {
        guard !id.isEmpty else { return }
        if let removed = removals[id], removed >= date { return }
        if let existing = saved[id], existing >= date { return }
        saved[id] = date
        removals.removeValue(forKey: id)
    }

    public mutating func remove(_ id: String, at date: Date) {
        if let existing = saved[id], existing > date { return }
        saved.removeValue(forKey: id)
        removals[id] = max(date, removals[id] ?? date)
    }

    /// The ledger both sides agree on: for every id the later of a save and a removal wins.
    public func merged(with other: SavedLedger) -> SavedLedger {
        var result = self
        for (id, date) in other.removals {
            result.removals[id] = max(date, result.removals[id] ?? date)
        }
        for (id, date) in other.saved {
            if let existing = result.saved[id], existing >= date { continue }
            result.saved[id] = date
        }
        result.dropSuperseded()
        return result
    }

    /// Forgets removals older than ``removalMemory``, so the ledger stays small.
    public func pruned(now: Date) -> SavedLedger {
        var result = self
        result.removals = removals.filter { now.timeIntervalSince($0.value) < Self.removalMemory }
        return result
    }

    /// What changed between `old` and `new` lists of saved ids, as this ledger records it at `date`: every id that
    /// appeared is saved and every id that went is removed.
    public mutating func record(from old: Set<String>, to new: [String: Date], at date: Date) {
        for (id, savedAt) in new where !old.contains(id) {
            save(id, at: savedAt)
        }
        for id in old where new[id] == nil {
            remove(id, at: date)
        }
    }

    private mutating func dropSuperseded() {
        for (id, removedAt) in removals {
            guard let savedAt = saved[id] else { continue }
            if savedAt > removedAt {
                removals.removeValue(forKey: id)
            } else {
                saved.removeValue(forKey: id)
            }
        }
    }
}
