import EmbrCore
import UIKit

/// The messages of one chat, newest last, with their layouts: what arrived, what was removed and what the list shows
/// while it follows the chat, is read back, searched or taken back with the picture.
actor MessageStore {
    /// What the list shows from: the live chat, or the chat as it was while the viewer is back in the stream.
    private var timeline = ChatTimeline()
    /// The live chat while the list shows the past.
    private var live: ChatTimeline?
    private var past: PastChat?
    /// How many looks at the past found nothing to begin with yet.
    private var looksInVain = 0
    private var paused = false
    private var pausedNewCount = 0
    private var frozenRows: [ChatRow] = []
    private var searchQuery = ""
    private var searchMatchIDs: [String] = []
    private var searchScannedThrough: String?
    private var searchLayouts: [String: LaidOutMessage] = [:]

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

    /// How many of the newest messages the live chat hands the list each batch, enough to fill a tall iPad several times
    /// over; reading back pauses the chat with a deeper window to scroll through.
    private let liveWindow = 200
    private let pausedWindow = ChatTimeline.layoutWindow
    /// How many messages of the past are laid out at most for a viewer who reads back further and further.
    private let readBackLimit = 3 * ChatTimeline.layoutWindow
    /// How many looks, four a second, the list stays as it is while the page it begins the past with is on its way.
    private let patience = 2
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
        return remove { filter.shouldHide($0.plainText) }
    }

    /// Takes messages out of everything the chat keeps; nil when the list did not change.
    private func remove(where matches: (ChatMessage) -> Bool) -> ChatSnapshot? {
        live?.remove(where: matches, layout: nil)
        frozenRows.removeAll { matches($0.message) }
        return timeline.remove(where: matches, layout: layout) ? currentSnapshot() : nil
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
        guard paused else {
            follow()
            return liveSnapshot()
        }
        self.paused = true
        frozenRows = Array(timeline.rows.suffix(pausedWindow))
        return frozenSnapshot()
    }

    /// Goes back to the newest message of what the list shows, out of reading back and out of a search.
    private func follow() {
        paused = false
        pausedNewCount = 0
        frozenRows = []
        searchQuery = ""
        searchLayouts = [:]
    }

    func setBlocked(_ ids: Set<String>) -> ChatSnapshot? {
        let ids = ids.filter { !$0.isEmpty }
        blockedUserIDs = ids
        guard !ids.isEmpty else { return nil }
        return remove { ids.contains($0.author.id) }
    }

    func block(_ userID: String) -> ChatSnapshot? {
        guard !userID.isEmpty else { return nil }
        blockedUserIDs.insert(userID)
        return remove { $0.author.id == userID } ?? currentSnapshot()
    }

    private func isSuppressed(_ message: ChatMessage) -> Bool {
        if !message.author.id.isEmpty && blockedUserIDs.contains(message.author.id) { return true }
        return filter.shouldHide(message.plainText)
    }

    /// Takes in what just arrived. While the list shows the past it is kept for later and nothing changes.
    func append(_ messages: [ChatMessage]) -> (ChatSnapshot, ChatActivity)? {
        guard !messages.isEmpty else { return nil }
        guard live == nil else {
            for message in messages where !isSuppressed(message) { live?.put(makeRow(message)) }
            live?.tidy()
            return nil
        }
        var added = 0
        var highlights: [ChatRow] = []
        for message in messages where !isSuppressed(message) {
            let row = makeRow(message)
            guard timeline.put(row), message.timestamp >= opened else { continue }
            added += 1
            let reason = row.laidOut.map(\.highlight) ?? highlighter.reason(for: message)
            if reason != nil { highlights.append(row) }
        }
        timeline.tidy()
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

    /// The newest messages of what the list shows, the past while it shows that, wherever the viewer reads in it.
    func newestShown(_ count: Int) -> [ChatMessage] {
        timeline.rows.suffix(count).map(\.message)
    }

    /// The newest messages nobody removed, oldest first, or the newest written by a moment on the stream's clock. A chat
    /// that does not reach back that far has none.
    func newest(_ count: Int, by moment: Double? = nil) -> [ChatMessage] {
        let rows = (live ?? timeline).rows
        let limit = moment.map(Date.init(timeIntervalSince1970:)) ?? .distantFuture
        var newest: [ChatMessage] = []
        for row in rows.reversed() where row.message.moderation == .visible && row.message.timestamp <= limit {
            newest.append(row.message)
            if newest.count == count { break }
        }
        return newest.reversed()
    }

    /// Leaves reading back, a search and the past for the live chat, as a chat does whose page has gone.
    func settle() {
        _ = showLive()
        follow()
    }

    /// The chat as it stands, for a screen that starts showing it; nil until anything arrived.
    func replaySnapshot() -> ChatSnapshot? {
        guard !timeline.rows.isEmpty else { return nil }
        let current = currentSnapshot()
        return ChatSnapshot(rows: current.rows, isPaused: current.isPaused, newCount: current.newCount, relayout: true)
    }

    /// Merges gap-backfill messages after a reconnect: skips ids already buffered and anything
    /// older than the newest buffered row (so trimmed history is never resurrected), then splices
    /// the remainder into the tail in timestamp order without disturbing existing rows.
    func merge(_ messages: [ChatMessage]) -> ChatSnapshot? {
        let chat = live ?? timeline
        let cutoff = chat.rows.last?.message.timestamp ?? .distantPast
        let missed = messages
            .filter { $0.timestamp >= cutoff && chat.position(of: $0.id) == nil && !isSuppressed($0) }
            .sorted { $0.timestamp < $1.timestamp }
        guard !missed.isEmpty else { return nil }
        guard live == nil else {
            live?.splice(missed.map(makeRow))
            live?.tidy()
            return nil
        }
        timeline.splice(missed.map(makeRow))
        timeline.tidy()
        if paused {
            pausedNewCount += missed.count
            return frozenSnapshot()
        }
        return liveSnapshot()
    }

    func applyModeration(_ state: ModerationState, messageID: String) -> ChatSnapshot? {
        live?.update(messageID) { $0.withModeration(state) }
        guard timeline.update(messageID, { $0.withModeration(state) }) else { return nil }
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

    /// Gives every message read aloud so far another sign.
    func setReadAloudMark(_ mark: SubtitleLook.Mark) -> ChatSnapshot? {
        let marked = (Array(timeline.messages) + (live.map { Array($0.messages) } ?? [])).filter { $0.readAloud.map { $0.mark != mark } ?? false }
        return change(Dictionary(marked.map { ($0.id, mark) }, uniquingKeysWith: { first, _ in first })) { $0.readAloud?.mark = $1 }
    }

    /// Changes messages by their ids and lays each out again where it is shown; nil when nothing changed.
    private func change<Value>(_ values: [String: Value], _ apply: (inout ChatMessage, Value) -> Void) -> ChatSnapshot? {
        var changed = false
        for (messageID, value) in values {
            if var message = live?.row(messageID)?.message {
                apply(&message, value)
                live?.update(messageID) { redrawn($0, as: message) }
            }
            guard let row = timeline.row(messageID) else { continue }
            var message = row.message
            apply(&message, value)
            guard message != row.message else { continue }
            timeline.update(messageID) { redrawn($0, as: message) }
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
        live?.update(where: { $0.author.id == userID }) { $0.withModeration(.timedOut) }
        let changed = timeline.update(where: { $0.author.id == userID }) { $0.withModeration(.timedOut) }
        if paused {
            for i in frozenRows.indices where frozenRows[i].message.author.id == userID {
                frozenRows[i] = frozenRows[i].withModeration(.timedOut)
            }
        }
        return changed ? currentSnapshot() : nil
    }

    /// A moderator cleared the chat as it is now, so a chat shown as it was stays.
    func clearChat() -> ChatSnapshot? {
        guard live == nil else {
            live?.update(where: { _ in true }) { $0.withModeration(.deleted) }
            return nil
        }
        timeline.update(where: { _ in true }) { $0.withModeration(.deleted) }
        if paused {
            for i in frozenRows.indices {
                frozenRows[i] = frozenRows[i].withModeration(.deleted)
            }
        }
        return currentSnapshot()
    }

    func thread(_ rootID: String, rootWidth: CGFloat, replyWidth: CGFloat) -> ChatThreadRows? {
        guard rootWidth > 0, let thread = ChatThread(rootID: rootID, in: timeline.messages.filter { !isSuppressed($0) }) else { return nil }
        let rootLayout = MessageLayout(width: rootWidth, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style, stacksName: true)
        let replyLayout = MessageLayout(width: replyWidth, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style, stacksName: true)
        return ChatThreadRows(thread: thread, rootLayout: rootLayout, replyLayout: replyLayout)
    }

    func history(of user: ChatUser, earlier: [ChatMessage], width: CGFloat) -> [ChatRow] {
        guard width > 0 else { return [] }
        let layout = MessageLayout(width: width, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style)
        let login = user.login.lowercased()
        let session = timeline.rows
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
        if let last = searchScannedThrough, let position = timeline.position(of: last) {
            start = position + 1
        } else {
            start = 0
            searchMatchIDs = []
        }
        if start < timeline.rows.count {
            for row in timeline.rows[start...] where matchesSearch(row) { searchMatchIDs.append(row.id) }
        }
        searchScannedThrough = timeline.rows.last?.id
        searchMatchIDs.removeAll { timeline.position(of: $0) == nil }
        return searchMatchIDs.compactMap { timeline.row($0).map(withLayout) }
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

    private func makeRow(_ message: ChatMessage) -> ChatRow {
        guard let layout else { return ChatRow(message: message) }
        return ChatRow(message: message, laidOut: layout.layout(message))
    }

    private func rebuildLayout() {
        guard width > 0 else { return }
        layout = MessageLayout(width: width, settings: settings, catalog: catalog, badges: badges, currentUserLogin: currentUserLogin, style: style)
        searchLayouts = [:]
        timeline.dropLayouts()
        timeline.layOutMissing(with: layout)
        live?.dropLayouts()
        for position in frozenRows.indices {
            frozenRows[position] = ChatRow(message: frozenRows[position].message, laidOut: layout?.layout(frozenRows[position].message))
        }
    }

    private func currentSnapshot() -> ChatSnapshot {
        if !searchQuery.isEmpty {
            return ChatSnapshot(rows: searchMatches(), isPaused: true, newCount: pausedNewCount)
        }
        return paused ? frozenSnapshot() : liveSnapshot()
    }

    private func liveSnapshot() -> ChatSnapshot {
        ChatSnapshot(rows: Array(timeline.rows.suffix(liveWindow)), isPaused: false, newCount: 0)
    }

    private func frozenSnapshot() -> ChatSnapshot {
        guard searchQuery.isEmpty else { return ChatSnapshot(rows: searchMatches(), isPaused: true, newCount: pausedNewCount) }
        return ChatSnapshot(rows: frozenRows, isPaused: true, newCount: pausedNewCount)
    }

    /// The chat as it was, a step further.
    struct PastStep: Sendable {
        /// Nil while the list stays as it is.
        var snapshot: ChatSnapshot?
        /// A page of the recording's chat to read for the next one.
        var ask: PastChat.Ask?
        /// The messages the list came to.
        var arrived: [ChatMessage] = []
        /// Whether the picture jumped, so a page that is still on its way is not worth waiting for.
        var jumped = false
    }

    /// Shows the chat as it was once everything written by `moment` was in it. What arrives from here on is kept for
    /// `showLive`.
    func showPast(at moment: Double, recording: RunningRecording?) -> PastStep {
        if live == nil {
            live = timeline
            past = PastChat()
        }
        let jumped = past?.move(to: moment, recording: recording) ?? false
        var step = stepBack()
        step.jumped = jumped
        return step
    }

    /// Takes in the page that was asked for, or that it could not be read.
    func take(_ page: RecordedChatPage?, for ask: PastChat.Ask) -> PastStep {
        guard past != nil else { return PastStep() }
        if let page {
            past?.take(page, for: ask, now: Date().timeIntervalSince1970)
        } else {
            past?.goWithout()
        }
        return stepBack()
    }

    /// The viewer reads the past back and comes near its oldest message.
    func showOlder() -> PastStep {
        guard past != nil, frozenRows.count < readBackLimit else { return PastStep() }
        past?.wantOlder()
        return stepBack()
    }

    func showLive() -> ChatSnapshot? {
        guard let live else { return nil }
        timeline = live
        self.live = nil
        past = nil
        follow()
        timeline.layOutMissing(with: layout)
        return ChatSnapshot(rows: liveSnapshot().rows, isPaused: false, newCount: 0, relayout: true)
    }

    private func stepBack() -> PastStep {
        guard let live else { return PastStep() }
        let change = past?.change(memory: live.messages)
        let ask = past?.missing(memoryFrom: live.rows.first?.message.timestamp.timeIntervalSince1970)
        guard let change else { return PastStep(snapshot: waiting(), ask: ask) }
        looksInVain = 0
        if change.restarts {
            timeline = ChatTimeline()
            follow()
        }
        let older = change.older.filter { !isSuppressed($0) }.map(recalled)
        let newer = change.newer.filter { !isSuppressed($0) }.map(recalled)
        timeline.prepend(older)
        for row in newer { timeline.put(row) }
        timeline.tidy()
        if paused {
            frozenRows = older + frozenRows
            pausedNewCount += newer.count
            if !older.isEmpty { searchScannedThrough = nil }
        }
        let current = currentSnapshot()
        let snapshot = ChatSnapshot(
            rows: current.rows, isPaused: current.isPaused, newCount: current.newCount, relayout: change.restarts,
            emptiness: ask == nil ? .nothingWritten : .loading
        )
        return PastStep(snapshot: snapshot, ask: ask, arrived: newer.map(\.message))
    }

    /// An empty list once the page the past begins with is late: what the list showed until then is from another moment
    /// than the picture, and may give away what is still to come.
    private func waiting() -> ChatSnapshot? {
        guard past?.hasBegun == false else { return nil }
        looksInVain += 1
        guard looksInVain == patience else { return nil }
        timeline = ChatTimeline()
        follow()
        return ChatSnapshot(rows: [], isPaused: false, newCount: 0, relayout: true, emptiness: .loading)
    }

    /// The row of a message shown again, as the live chat has it when it does.
    private func recalled(_ message: ChatMessage) -> ChatRow {
        guard let row = live?.row(message.id), row.laidOut != nil else { return makeRow(message) }
        return row
    }
}
