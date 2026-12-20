import Foundation

/// How far into each past broadcast the viewer got, as it travels between their devices, so a video left on the
/// iPhone continues on the iPad. Every entry carries when it was written and the later write wins per video. Taking a
/// video out of Continue Watching writes a cleared entry, which wins over the older position on every device.
public nonisolated struct ProgressLedger: Codable, Sendable, Equatable {
    public nonisolated struct Entry: Codable, Sendable, Equatable {
        /// Seconds into the video; nil once the viewer took it out of Continue Watching.
        public let position: TimeInterval?
        public let at: Date

        public init(position: TimeInterval?, at: Date) {
            self.position = position
            self.at = at
        }
    }

    public private(set) var entries: [String: Entry]

    /// How many videos the ledger remembers, the ones written last.
    public static let capacity = 300

    public init(entries: [String: Entry] = [:]) {
        self.entries = entries
    }

    public mutating func record(_ id: String, position: TimeInterval?, at date: Date) {
        guard !id.isEmpty else { return }
        if let existing = entries[id], existing.at > date { return }
        entries[id] = Entry(position: position, at: date)
    }

    public func merged(with other: ProgressLedger) -> ProgressLedger {
        var result = self
        for (id, entry) in other.entries {
            if let existing = result.entries[id], Self.keeps(existing, over: entry) { continue }
            result.entries[id] = entry
        }
        return result
    }

    /// Forgets what is older than Continue Watching keeps and anything past ``capacity``, the oldest first.
    public func pruned(now: Date) -> ProgressLedger {
        let recent = entries.filter { now.timeIntervalSince($0.value.at) < LibraryShelf.continueMemory }
        guard recent.count > Self.capacity else { return ProgressLedger(entries: recent) }
        let kept = recent.sorted { lhs, rhs in lhs.value.at == rhs.value.at ? lhs.key < rhs.key : lhs.value.at > rhs.value.at }
            .prefix(Self.capacity)
        return ProgressLedger(entries: Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) }))
    }

    /// The later entry wins; at the same moment a cleared entry wins, then the further position, so every device
    /// settles on the same one.
    private static func keeps(_ existing: Entry, over incoming: Entry) -> Bool {
        if existing.at != incoming.at { return existing.at > incoming.at }
        switch (existing.position, incoming.position) {
        case (nil, _): return true
        case (_, nil): return false
        case let (mine?, theirs?): return mine >= theirs
        }
    }
}
