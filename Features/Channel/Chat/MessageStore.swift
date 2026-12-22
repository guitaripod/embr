import EmbrCore
import UIKit

/// The messages of one chat, newest last, with their layouts: what arrived, what was removed and what the list shows
/// while it follows the chat, is read back or searched.
actor MessageStore {
    private var rows: [ChatRow] = []
    private var index: [String: Int] = [:]
    private var paused = false
    private var pausedNewCount = 0
    private var frozenRows: [ChatRow] = []
    private var searchQuery = ""
    private var searchMatchIDs: [String] = []
    private var searchScannedThrough: String?
    private var searchLayouts: [String: LaidOutMessage] = [:]
    private var layoutFloor = 0

    private var catalog = EmoteCatalog()
    private var badges = BadgeCatalog()
    private var settings: Settings
    private var layoutKey: ChatLayoutKey
    private var style: ChatStyle?
    private var width: CGFloat = 0
    private var layout: MessageLayout?
    private let currentUserLogin: String?
    private var highlighter: ChatHighlighter
    private var blockedUserIDs: Set<String> = []
    private var filter: ContentFilter

    private let capacity = 5000
    private let trimFraction = 0.2
    /// How many of the newest messages the live chat hands the list each batch, enough to fill a tall iPad several times
    /// over; reading back pauses the chat with a deeper window to scroll through.
    private let liveWindow = 200
    private let pausedWindow = 1000
    /// Only this many of the newest messages keep their layout; older ones are laid out again if a search or a
    /// user's history brings them back, so a long session does not hold thousands of attributed strings.
    private var layoutWindow: Int { pausedWindow }
    private let opened = Date().addingTimeInterval(-5)

    init(settings: Settings, currentUserLogin: String?, filter: ContentFilter) {
        self.settings = settings
        self.layoutKey = settings.chatLayoutKey
        self.currentUserLogin = currentUserLogin
        self.filter = filter
        self.highlighter = settings.makeHighlighter(login: currentUserLogin)
    }

    /// Lays every message out again when something chat layout depends on changed.
    func updateSettings(_ settings: Settings, style: ChatStyle?) -> ChatSnapshot? {
        let key = settings.chatLayoutKey
        guard key != layoutKey || style != self.style else { return nil }
        self.style = style
        self.settings = settings
        highlighter = settings.makeHighlighter(login: currentUserLogin)
        layoutKey = key
        rebuildLayout()
        return replaySnapshot()
    }

    /// Applies an updated content filter, dropping any buffered messages that now match so
    /// the change takes effect on already-received chat, not just future messages.
    func setFilter(_ filter: ContentFilter) -> ChatSnapshot? {
        guard filter != self.filter else { return nil }
        self.filter = filter
        guard !filter.isEmpty else { return nil }
        let before = rows.count
        rows.removeAll { filter.shouldHide($0.message.plainText) }
        frozenRows.removeAll { filter.shouldHide($0.message.plainText) }
        guard rows.count != before else { return nil }
        rebuildIndex()
        layOutWindow()
        return currentSnapshot()
    }

    func updateWidth(_ width: CGFloat) -> ChatSnapshot? {
        guard width > 0, width != self.width else { return nil }
        self.width = width
        rebuildLayout()
        return replaySnapshot()
    }

    func setCatalogs(catalog: EmoteCatalog, badges: BadgeCatalog) {
        self.catalog = catalog
        self.badges = badges
        rebuildLayout()
    }

    func setPaused(_ paused: Bool) -> ChatSnapshot? {
        guard paused != self.paused else { return nil }
        self.paused = paused
        if !paused {
            pausedNewCount = 0
            frozenRows = []
            searchQuery = ""
            searchLayouts = [:]
            return liveSnapshot()
        }
        frozenRows = Array(rows.suffix(pausedWindow))
        return frozenSnapshot()
    }

    func setBlocked(_ ids: Set<String>) -> ChatSnapshot? {
        let ids = ids.filter { !$0.isEmpty }
        blockedUserIDs = ids
        guard !ids.isEmpty else { return nil }
        let before = rows.count
        rows.removeAll { ids.contains($0.message.author.id) }
        frozenRows.removeAll { ids.contains($0.message.author.id) }
        guard rows.count != before else { return nil }
        rebuildIndex()
        layOutWindow()
        return currentSnapshot()
    }

    func block(_ userID: String) -> ChatSnapshot? {
        guard !userID.isEmpty else { return nil }
        blockedUserIDs.insert(userID)
        let before = rows.count
        rows.removeAll { $0.message.author.id == userID }
        frozenRows.removeAll { $0.message.author.id == userID }
        if rows.count != before {
            rebuildIndex()
            layOutWindow()
        }
        return currentSnapshot()
    }

    private func isSuppressed(_ message: ChatMessage) -> Bool {
        if !message.author.id.isEmpty && blockedUserIDs.contains(message.author.id) { return true }
        return filter.shouldHide(message.plainText)
    }

    func append(_ messages: [ChatMessage]) -> (ChatSnapshot, ChatActivity)? {
        guard !messages.isEmpty else { return nil }
        var added = 0
        var highlights: [ChatRow] = []
        for message in messages {
            if isSuppressed(message) { continue }
            let row = makeRow(message)
            if let existing = index[message.id] {
                rows[existing] = row
            } else {
                index[message.id] = rows.count
                rows.append(row)
                if message.timestamp >= opened {
                    added += 1
                    let reason = row.laidOut.map(\.highlight) ?? highlighter.reason(for: message)
                    if reason != nil { highlights.append(row) }
                }
            }
        }
        trimIfNeeded()
        releaseOldLayouts()
        let snapshot: ChatSnapshot
        if paused {
            pausedNewCount += added
            snapshot = frozenSnapshot()
        } else {
            snapshot = liveSnapshot()
        }
        let activity = ChatActivity(added: added, highlights: highlights)
        return (ChatSnapshot(rows: snapshot.rows, isPaused: snapshot.isPaused, newCount: snapshot.newCount, alerts: highlights.count), activity)
    }

    /// The chat as it stands now.
    func snapshot() -> ChatSnapshot {
        currentSnapshot()
    }

    /// The chat as it stands, for a screen that starts showing it; nil until anything arrived.
    func replaySnapshot() -> ChatSnapshot? {
        guard !rows.isEmpty else { return nil }
        let current = currentSnapshot()
        return ChatSnapshot(rows: current.rows, isPaused: current.isPaused, newCount: current.newCount, relayout: true)
    }

    /// Merges gap-backfill messages after a reconnect: skips ids already buffered and anything
    /// older than the newest buffered row (so trimmed history is never resurrected), then splices
    /// the remainder into the tail in timestamp order without disturbing existing rows.
    func merge(_ messages: [ChatMessage]) -> ChatSnapshot? {
        let cutoff = rows.last?.message.timestamp ?? .distantPast
        let missed = messages
            .filter { $0.timestamp >= cutoff && index[$0.id] == nil && !isSuppressed($0) }
            .sorted { $0.timestamp < $1.timestamp }
        guard !missed.isEmpty else { return nil }
        spliceAtTail(missed)
        trimIfNeeded()
        rebuildIndex()
        if paused {
            pausedNewCount += missed.count
            return frozenSnapshot()
        }
        return liveSnapshot()
    }

    /// Merge-appends timestamp-sorted backfill rows at the buffer tail, keeping existing
    /// equal-timestamp rows in place ahead of the inserted ones.
    private func spliceAtTail(_ missed: [ChatMessage]) {
        var splice = rows.count
        while splice > 0, rows[splice - 1].message.timestamp > missed[0].timestamp {
            splice -= 1
        }
        let tail = Array(rows[splice...])
        rows.removeSubrange(splice...)
        var pending = missed[...]
        for row in tail {
            while let next = pending.first, next.timestamp < row.message.timestamp {
                rows.append(makeRow(next))
                pending.removeFirst()
            }
            rows.append(row)
        }
        rows.append(contentsOf: pending.map(makeRow))
    }

    func applyModeration(_ state: ModerationState, messageID: String) -> ChatSnapshot? {
        guard let position = index[messageID] else { return nil }
        rows[position] = rows[position].withModeration(state)
        if paused, let i = frozenRows.firstIndex(where: { $0.message.id == messageID }) {
            frozenRows[i] = frozenRows[i].withModeration(state)
        }
        return currentSnapshot()
    }

    /// Puts translations under their messages, or takes one away for nil.
    func setTranslations(_ translations: [String: String?]) -> ChatSnapshot? {
        change(translations) { $0.translation = $1 }
    }

    /// Marks messages the streamer read aloud. One that was removed meanwhile stays as it is.
    func setReadAloud(_ moments: [String: ReadAloud]) -> ChatSnapshot? {
        change(moments) { message, moment in
            if message.moderation == .visible { message.readAloud = moment }
        }
    }

    /// Changes messages by their ids and lays each out again where it is shown; nil when nothing changed.
    private func change<Value>(_ values: [String: Value], _ apply: (inout ChatMessage, Value) -> Void) -> ChatSnapshot? {
        var changed = false
        for (messageID, value) in values {
            guard let position = index[messageID] else { continue }
            var message = rows[position].message
            apply(&message, value)
            guard message != rows[position].message else { continue }
            rows[position] = redrawn(rows[position], as: message)
            if let i = frozenRows.firstIndex(where: { $0.message.id == messageID }) {
                frozenRows[i] = redrawn(frozenRows[i], as: message)
            }
            searchLayouts[messageID] = nil
            changed = true
        }
        return changed ? currentSnapshot() : nil
    }

    private func redrawn(_ row: ChatRow, as message: ChatMessage) -> ChatRow {
        ChatRow(message: message, laidOut: row.laidOut == nil ? nil : layout?.layout(message))
    }

    func clearUser(_ userID: String) -> ChatSnapshot? {
        var changed = false
        for position in rows.indices where rows[position].message.author.id == userID {
            rows[position] = rows[position].withModeration(.timedOut)
            changed = true
        }
        if paused {
            for i in frozenRows.indices where frozenRows[i].message.author.id == userID {
                frozenRows[i] = frozenRows[i].withModeration(.timedOut)
            }
        }
        return changed ? currentSnapshot() : nil
    }

    func clearChat() -> ChatSnapshot? {
        for position in rows.indices {
            rows[position] = rows[position].withModeration(.deleted)
        }
        if paused {
            for i in frozenRows.indices {
                frozenRows[i] = frozenRows[i].withModeration(.deleted)
            }
        }
        return currentSnapshot()
    }

    func thread(_ rootID: String, rootWidth: CGFloat, replyWidth: CGFloat) -> ChatThreadRows? {
        guard rootWidth > 0, let thread = ChatThread(rootID: rootID, in: rows.map(\.message).filter { !isSuppressed($0) }) else { return nil }
        let rootLayout = MessageLayout(width: rootWidth, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style)
        let replyLayout = MessageLayout(width: replyWidth, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style)
        return ChatThreadRows(thread: thread, rootLayout: rootLayout, replyLayout: replyLayout)
    }

    func history(of user: ChatUser, earlier: [ChatMessage], width: CGFloat) -> [ChatRow] {
        guard width > 0 else { return [] }
        let layout = MessageLayout(width: width, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style)
        let login = user.login.lowercased()
        let session = rows
            .filter { user.id.isEmpty ? $0.message.author.login.lowercased() == login : $0.message.author.id == user.id }
            .map(\.message)
        let seen = Set(session.map(\.id))
        return (earlier.filter { !seen.contains($0.id) && !isSuppressed($0) } + session)
            .sorted { $0.timestamp < $1.timestamp }
            .suffix(400)
            .map { ChatRow(message: $0, laidOut: layout.layout($0)) }
    }

    /// Narrows the paused chat to messages matching the query, and keeps it narrowed while new messages arrive; an
    /// empty query goes back to the chat as it was paused.
    func search(_ query: String) -> ChatSnapshot {
        searchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        searchMatchIDs = []
        searchScannedThrough = nil
        searchLayouts = [:]
        return currentSnapshot()
    }

    /// The messages matching the query. Each message is checked once: later calls only look at what arrived since,
    /// and drop matches that were trimmed or blocked away.
    private func searchMatches() -> [ChatRow] {
        let start: Int
        if let last = searchScannedThrough, let position = index[last] {
            start = position + 1
        } else {
            start = 0
            searchMatchIDs = []
        }
        if start < rows.count {
            for row in rows[start...] where matchesSearch(row) { searchMatchIDs.append(row.id) }
        }
        searchScannedThrough = rows.last?.id
        searchMatchIDs.removeAll { index[$0] == nil }
        return searchMatchIDs.compactMap { id in index[id].map { withLayout(rows[$0]) } }
    }

    private func matchesSearch(_ row: ChatRow) -> Bool {
        row.message.author.displayName.lowercased().contains(searchQuery)
            || row.message.author.login.lowercased().contains(searchQuery)
            || row.message.plainText.lowercased().contains(searchQuery)
    }

    /// A row ready to draw: older rows that gave up their layout get one again, kept for as long as the search that
    /// found them, so new batches arriving under a search do not lay the same matches out again.
    private func withLayout(_ row: ChatRow) -> ChatRow {
        guard row.laidOut == nil, let layout else { return row }
        if let cached = searchLayouts[row.id] { return ChatRow(message: row.message, laidOut: cached) }
        let laidOut = layout.layout(row.message)
        searchLayouts[row.id] = laidOut
        return ChatRow(message: row.message, laidOut: laidOut)
    }

    /// Frees the layouts of messages that slid out of the window the chat can show without a search.
    private func releaseOldLayouts() {
        let target = max(0, rows.count - layoutWindow)
        guard target > layoutFloor else { return }
        for position in layoutFloor..<target { rows[position].laidOut = nil }
        layoutFloor = target
    }

    /// Lays out any message inside the window that has no layout, as after blocked messages were removed and older
    /// ones moved into it.
    private func layOutWindow() {
        guard let layout else { return }
        let start = max(0, rows.count - layoutWindow)
        layoutFloor = start
        for position in start..<rows.count where rows[position].laidOut == nil {
            rows[position].laidOut = layout.layout(rows[position].message)
        }
    }

    private func makeRow(_ message: ChatMessage) -> ChatRow {
        guard let layout else { return ChatRow(message: message) }
        return ChatRow(message: message, laidOut: layout.layout(message))
    }

    private func rebuildLayout() {
        guard width > 0 else { return }
        layout = MessageLayout(width: width, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style)
        searchLayouts = [:]
        let start = max(0, rows.count - layoutWindow)
        for position in rows.indices {
            rows[position].laidOut = position >= start ? layout?.layout(rows[position].message) : nil
        }
        layoutFloor = start
        for position in frozenRows.indices {
            frozenRows[position] = ChatRow(message: frozenRows[position].message, laidOut: layout?.layout(frozenRows[position].message))
        }
    }

    private func trimIfNeeded() {
        guard rows.count > capacity else { return }
        let drop = Int(Double(capacity) * trimFraction)
        rows.removeFirst(drop)
        layoutFloor = max(0, layoutFloor - drop)
        rebuildIndex()
    }

    private func rebuildIndex() {
        index.removeAll(keepingCapacity: true)
        for (position, row) in rows.enumerated() {
            index[row.message.id] = position
        }
    }

    private func currentSnapshot() -> ChatSnapshot {
        if !searchQuery.isEmpty {
            return ChatSnapshot(rows: searchMatches(), isPaused: true, newCount: pausedNewCount)
        }
        return paused ? frozenSnapshot() : liveSnapshot()
    }

    private func liveSnapshot() -> ChatSnapshot {
        let window = rows.suffix(liveWindow)
        return ChatSnapshot(rows: Array(window), isPaused: false, newCount: 0)
    }

    private func frozenSnapshot() -> ChatSnapshot {
        guard searchQuery.isEmpty else { return ChatSnapshot(rows: searchMatches(), isPaused: true, newCount: pausedNewCount) }
        return ChatSnapshot(rows: frozenRows, isPaused: true, newCount: pausedNewCount)
    }
}
