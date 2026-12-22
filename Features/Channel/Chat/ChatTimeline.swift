import EmbrCore
import UIKit

/// One run of chat messages, newest last. Only the newest ones keep their layout; older ones are laid out again if a
/// search or a user's history brings them back, so a long session does not hold thousands of attributed strings.
struct ChatTimeline {
    static let layoutWindow = 1000
    private static let capacity = 5000
    private static let trimmed = 1000

    private(set) var rows: [ChatRow] = []
    private var index: [String: Int] = [:]
    private var layoutFloor = 0

    var messages: LazyMapCollection<[ChatRow], ChatMessage> { rows.lazy.map(\.message) }

    func position(of id: String) -> Int? { index[id] }

    func row(_ id: String) -> ChatRow? { index[id].map { rows[$0] } }

    /// Adds a row at the end, or puts it in the place of the one with its id. Returns whether it was new.
    @discardableResult
    mutating func put(_ row: ChatRow) -> Bool {
        if let existing = index[row.id] {
            rows[existing] = row
            return false
        }
        index[row.id] = rows.count
        rows.append(row)
        return true
    }

    mutating func prepend(_ older: [ChatRow]) {
        let older = older.filter { index[$0.id] == nil }
        guard !older.isEmpty else { return }
        rows.insert(contentsOf: older, at: 0)
        rebuildIndex()
    }

    /// Lets go of the oldest messages of a very long chat, and of the layouts of those that slid out of what the chat can
    /// show without a search.
    mutating func tidy() {
        if rows.count > Self.capacity {
            rows.removeFirst(Self.trimmed)
            layoutFloor = max(0, layoutFloor - Self.trimmed)
            rebuildIndex()
        }
        let target = max(0, rows.count - Self.layoutWindow)
        guard target > layoutFloor else { return }
        for position in layoutFloor..<target { rows[position].laidOut = nil }
        layoutFloor = target
    }

    /// Merge-appends timestamp-sorted backfill rows at the end, keeping existing equal-timestamp rows in place ahead of
    /// the inserted ones.
    mutating func splice(_ missed: [ChatRow]) {
        guard let first = missed.first else { return }
        var splice = rows.count
        while splice > 0, rows[splice - 1].message.timestamp > first.message.timestamp {
            splice -= 1
        }
        let tail = Array(rows[splice...])
        rows.removeSubrange(splice...)
        var pending = missed[...]
        for row in tail {
            while let next = pending.first, next.message.timestamp < row.message.timestamp {
                rows.append(next)
                pending.removeFirst()
            }
            rows.append(row)
        }
        rows.append(contentsOf: pending)
        rebuildIndex()
    }

    /// Changes the row with this id. Returns whether there is one.
    @discardableResult
    mutating func update(_ id: String, _ change: (ChatRow) -> ChatRow) -> Bool {
        guard let position = index[id] else { return false }
        rows[position] = change(rows[position])
        return true
    }

    /// Changes every row that matches. Returns whether any did.
    @discardableResult
    mutating func update(where matches: (ChatMessage) -> Bool, _ change: (ChatRow) -> ChatRow) -> Bool {
        var changed = false
        for position in rows.indices where matches(rows[position].message) {
            rows[position] = change(rows[position])
            changed = true
        }
        return changed
    }

    /// Removes every message that matches and lays out the older ones that moved into view. Returns whether any did.
    @discardableResult
    mutating func remove(where matches: (ChatMessage) -> Bool, layout: MessageLayout?) -> Bool {
        let before = rows.count
        rows.removeAll { matches($0.message) }
        guard rows.count != before else { return false }
        rebuildIndex()
        layOutMissing(with: layout)
        return true
    }

    /// Lays out any message the chat can show without a search that has no layout.
    mutating func layOutMissing(with layout: MessageLayout?) {
        guard let layout else { return }
        layoutFloor = max(0, rows.count - Self.layoutWindow)
        for position in layoutFloor..<rows.count where rows[position].laidOut == nil {
            rows[position].laidOut = layout.layout(rows[position].message)
        }
    }

    mutating func dropLayouts() {
        for position in rows.indices { rows[position].laidOut = nil }
    }

    private mutating func rebuildIndex() {
        index.removeAll(keepingCapacity: true)
        for (position, row) in rows.enumerated() { index[row.id] = position }
    }
}
