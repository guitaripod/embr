import UIKit
import Combine
import EmbrCore

@MainActor
final class ChatViewModel {
    let snapshotSubject = PassthroughSubject<ChatSnapshot, Never>()
    let connectionSubject = PassthroughSubject<ConnectionStatus, Never>()
    let roomStateSubject = PassthroughSubject<RoomState, Never>()
    let catalogSubject = PassthroughSubject<EmoteCatalog, Never>()
    let noticeSubject = PassthroughSubject<SystemNotice, Never>()
    let activitySubject = PassthroughSubject<ChatActivity, Never>()
    let moderationSubject = PassthroughSubject<ModerationQueue, Never>()
    /// Each batch of live messages as it arrives, for Studio's spam-wave check.
    let arrivalsSubject = PassthroughSubject<[ChatMessage], Never>()
    private(set) var moderation = ModerationQueue()
    let presence = ChatPresence()

    private let room: ChatRoom
    private let reporter: ReportClient
    private let settings: SettingsStore
    private var style: ChatStyle?

    let store: MessageStore
    private var consumeTask: Task<Void, Never>?
    private var replyParentID: String?
    private var cancellables = Set<AnyCancellable>()
    private var pendingWidth: CGFloat?
    private var widthTask: Task<Void, Never>?
    private var moderationSnapshotTask: Task<Void, Never>?
    private var lastCatalog: EmoteCatalog?
    private var lastRoomState: RoomState?
    private var lastConnection: ConnectionStatus?
    private var hold: ChatHold
    private var holdTask: Task<Void, Never>?
    private var translationQueue: [PendingTranslation] = []
    private var translationTask: Task<Void, Never>?

    /// The emotes the chat knows, so a translation leaves them alone.
    var catalog: EmoteCatalog { lastCatalog ?? EmoteCatalog() }
    /// The channel's and Twitch's badges as last loaded, for drawing them outside the chat.
    private(set) var badgeCatalog = BadgeCatalog()

    init(
        room: ChatRoom,
        settings: SettingsStore = SettingsStore.shared,
        currentUserLogin: String? = nil,
        reporter: ReportClient = .shared
    ) {
        self.room = room
        self.reporter = reporter
        self.settings = settings
        hold = ChatHold(viewer: currentUserLogin)
        self.store = MessageStore(
            settings: settings.current,
            currentUserLogin: currentUserLogin,
            filter: settings.current.makeContentFilter()
        )
        Task { [weak self] in
            guard let self else { return }
            let ids = Set(await DatabaseManager.shared.blockedUsers().map(\.userID))
            self.presence.block(ids)
            if let snapshot = await self.store.setBlocked(ids) {
                self.snapshotSubject.send(snapshot)
            }
        }
        settings.changes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] settings in
                self?.applyContentFilter(settings.makeContentFilter())
            }
            .store(in: &cancellables)
        settings.changes
            .map(\.moderatorToolsEnabled)
            .removeDuplicates()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.clearModeration() }
            .store(in: &cancellables)
        settings.changes
            .map { _ in () }
            .merge(with: SupporterStore.shared.changes, NotificationCenter.default.publisher(for: .supporterLookTasteChanged).map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.applyLayoutSettings() }
            .store(in: &cancellables)
    }

    /// A channel's live chat as `viewer` reads it, or as someone signed out does.
    static func live(in channel: ChannelInfo, viewer: String?) -> ChatViewModel {
        ChatViewModel(room: AppContainer.shared.makeChatRoom(channel: channel, loggedIn: viewer != nil), currentUserLogin: viewer)
    }

    /// Empties the moderation queue once Moderator Tools is turned off, which hides its bar and closes the queue.
    private func clearModeration() {
        guard !moderation.isEmpty else { return }
        moderation = ModerationQueue()
        moderationSubject.send(moderation)
    }

    /// Draws the open chat again when its text size, font or a supporter's look changed.
    private func applyLayoutSettings() {
        let current = settings.current
        let style = style
        Task { [weak self] in
            guard let self else { return }
            if let snapshot = await self.store.updateSettings(current, style: style) {
                self.snapshotSubject.send(snapshot)
            }
        }
    }

    /// Draws this chat in a style of its own, or as every other chat when nil.
    func setStyle(_ style: ChatStyle?) {
        self.style = style
        applyLayoutSettings()
    }

    private func applyContentFilter(_ filter: ContentFilter) {
        Task { [weak self] in
            guard let self else { return }
            if let snapshot = await self.store.setFilter(filter) {
                self.snapshotSubject.send(snapshot)
            }
        }
    }

    /// Blocks a user: hides their messages from this feed instantly, persists the block, and
    /// notifies the developer of the offending content (App Store Guideline 1.2 — blocking
    /// must remove content from the feed and report it for review).
    func block(userID: String, login: String, message: ChatMessage? = nil, channelLogin: String? = nil) {
        notifyDeveloperOfBlock(login: login, authorID: userID, message: message, channelLogin: channelLogin)
        guard !userID.isEmpty else {
            noticeSubject.send(SystemNotice(text: String(localized: "Blocked \(login).")))
            return
        }
        presence.block([userID])
        Task { [weak self] in
            guard let self else { return }
            await DatabaseManager.shared.setBlockedUser(userID: userID, login: login)
            if let snapshot = await self.store.block(userID) {
                self.snapshotSubject.send(snapshot)
            }
            self.noticeSubject.send(SystemNotice(text: String(localized: "Blocked \(login). Their messages are now hidden.")))
        }
    }

    private func notifyDeveloperOfBlock(login: String, authorID: String?, message: ChatMessage?, channelLogin: String?) {
        let reporter = self.reporter
        let resolvedAuthorID = (message?.author.id).flatMap { $0.isEmpty ? nil : $0 } ?? authorID.flatMap { $0.isEmpty ? nil : $0 }
        Task {
            await reporter.submit(
                WorkerAPI.ReportRequest(
                    channel: channelLogin,
                    messageID: message?.id,
                    authorID: resolvedAuthorID,
                    authorLogin: login,
                    reason: "Blocked abusive user",
                    text: message?.plainText
                )
            )
        }
    }

    /// Flags a message for developer review and immediately hides the author so the
    /// reporter stops seeing their content (App Store Guideline 1.2).
    func report(message: ChatMessage, reason: String, channelLogin: String?) {
        Task { [weak self] in
            guard let self else { return }
            let authorID = message.author.id
            if !authorID.isEmpty {
                await DatabaseManager.shared.setBlockedUser(userID: authorID, login: message.author.login)
                if let snapshot = await self.store.block(authorID) {
                    self.snapshotSubject.send(snapshot)
                }
                self.noticeSubject.send(SystemNotice(text: String(localized: "Reported \(message.author.login). Their messages are now hidden.")))
            } else {
                self.noticeSubject.send(SystemNotice(text: String(localized: "Reported \(message.author.login).")))
            }
            await self.reporter.submit(
                WorkerAPI.ReportRequest(
                    channel: channelLogin,
                    messageID: message.id,
                    authorID: authorID.isEmpty ? nil : authorID,
                    authorLogin: message.author.login,
                    reason: reason,
                    text: message.plainText
                )
            )
        }
    }

    func deleteMessage(messageID: String) {
        moderate(String(localized: "delete the message", comment: "What failed in \"Couldn't … — reason\"; it carries the preposition or case that sentence needs")) { try await self.room.deleteMessage(messageID) }
    }

    func banUser(userID: String) {
        moderate(String(localized: "ban", comment: "What failed in \"Couldn't … — reason\"; it carries the preposition or case that sentence needs")) { try await self.room.banUser(userID: userID, duration: nil, reason: nil) }
    }

    func timeoutUser(userID: String, duration: Int) {
        moderate(String(localized: "time out", comment: "What failed in \"Couldn't … — reason\"; it carries the preposition or case that sentence needs")) { try await self.room.banUser(userID: userID, duration: duration, reason: nil) }
    }

    /// Lets a held message into chat, or keeps it out; it leaves the queue at once and comes back if Twitch refuses.
    func resolveHeld(_ held: HeldMessage, allow: Bool) {
        moderation.held.removeAll { $0.id == held.id }
        moderationSubject.send(moderation)
        Task {
            do {
                try await room.resolveHeldMessage(held.id, allow: allow)
            } catch {
                moderation.held.insert(held, at: 0)
                moderationSubject.send(moderation)
                noticeSubject.send(SystemNotice(text: String(localized: "Couldn't resolve the held message — \(Self.describeCommandError(error))"), isError: true))
            }
        }
    }

    func resolveUnbanRequest(_ request: UnbanRequest, approve: Bool) {
        moderation.requests.removeAll { $0.id == request.id }
        moderationSubject.send(moderation)
        Task {
            do {
                try await room.resolveUnbanRequest(request.id, approve: approve)
            } catch {
                moderation.requests.insert(request, at: 0)
                moderationSubject.send(moderation)
                noticeSubject.send(SystemNotice(text: String(localized: "Couldn't answer the unban request — \(Self.describeCommandError(error))"), isError: true))
            }
        }
    }

    var channelID: String {
        get async { await room.channelID }
    }

    func unbanUser(userID: String) {
        moderate(String(localized: "unban", comment: "What failed in \"Couldn't … — reason\"; it carries the preposition or case that sentence needs")) { try await self.room.unbanUser(userID: userID) }
    }

    /// What one chatter said while this chat was open, after what they said `earlier`, laid out at the width of their
    /// card.
    func history(of user: ChatUser, earlier: [ChatMessage] = [], width: CGFloat) async -> [ChatRow] {
        await store.history(of: user, earlier: earlier, width: width)
    }

    func thread(_ rootID: String, rootWidth: CGFloat, replyWidth: CGFloat) async -> ChatThreadRows? {
        await store.thread(rootID, rootWidth: rootWidth, replyWidth: replyWidth)
    }

    /// Sends a reply from a thread, leaving the reply the chat's own composer may have set alone.
    func send(_ text: String, replyingTo parentID: String) async throws -> SendResult {
        try await room.send(text, replyParentID: parentID)
    }

    private func moderate(_ label: String, _ op: @escaping () async throws -> Void) {
        Task {
            do { try await op() }
            catch { noticeSubject.send(SystemNotice(text: String(localized: "Couldn't \(label) — \(Self.describeCommandError(error))"), isError: true)) }
        }
    }

    enum CommandResult: Sendable { case notCommand, handled }

    func runCommand(_ text: String) async -> CommandResult {
        guard text.hasPrefix("/") else { return .notCommand }
        let parts = text.dropFirst().split(separator: " ").map(String.init)
        guard let cmd = parts.first?.lowercased() else { return .notCommand }
        let args = Array(parts.dropFirst())
        let targetLogin = args.first.map { $0.hasPrefix("@") ? String($0.dropFirst()) : $0 }

        switch cmd {
        case "help":
            noticeSubject.send(SystemNotice(text: String(localized: "Commands: /ban /timeout <sec> /unban /block /unblock <user>")))
            return .handled
        case "ban", "timeout", "unban", "block", "unblock":
            guard let login = targetLogin, !login.isEmpty else {
                noticeSubject.send(SystemNotice(text: String(localized: "Usage: /\(cmd) <user>"), isError: true))
                return .handled
            }
            guard let user = await room.lookupUser(login: login) else {
                noticeSubject.send(SystemNotice(text: String(localized: "User \(login) not found"), isError: true))
                return .handled
            }
            await runUserCommand(cmd, user: user, login: login, args: args)
            return .handled
        default:
            return .notCommand
        }
    }

    private func runUserCommand(_ cmd: String, user: TwitchUser, login: String, args: [String]) async {
        do {
            switch cmd {
            case "ban":
                let reason = args.dropFirst().joined(separator: " ")
                try await room.banUser(userID: user.id, duration: nil, reason: reason.isEmpty ? nil : reason)
                noticeSubject.send(SystemNotice(text: String(localized: "Banned \(login)")))
            case "timeout":
                let seconds = args.count > 1 ? (Int(args[1]) ?? 600) : 600
                try await room.banUser(userID: user.id, duration: seconds, reason: nil)
                noticeSubject.send(SystemNotice(text: String(localized: "Timed out \(login) for \(seconds)s")))
            case "unban":
                try await room.unbanUser(userID: user.id)
                noticeSubject.send(SystemNotice(text: String(localized: "Unbanned \(login)")))
            case "block":
                await DatabaseManager.shared.setBlockedUser(userID: user.id, login: user.login)
                if let snapshot = await store.block(user.id) { snapshotSubject.send(snapshot) }
                notifyDeveloperOfBlock(login: user.login, authorID: user.id, message: nil, channelLogin: nil)
                noticeSubject.send(SystemNotice(text: String(localized: "Blocked \(login)")))
            case "unblock":
                await DatabaseManager.shared.removeBlockedUser(userID: user.id)
                noticeSubject.send(SystemNotice(text: String(localized: "Unblocked \(login) · reopen chat to show")))
            default:
                break
            }
        } catch {
            noticeSubject.send(SystemNotice(text: String(localized: "Failed: /\(cmd) \(login) — \(Self.describeCommandError(error))"), isError: true))
        }
    }

    private static func describeCommandError(_ error: Error) -> String {
        guard let api = error as? APIError else { return String(localized: "error") }
        switch api {
        case .unauthorized: return String(localized: "sign in required")
        case .forbidden: return String(localized: "not a moderator here")
        case .rateLimited: return String(localized: "rate limited")
        default: return String(localized: "error")
        }
    }

    var currentReplyParentID: String? { replyParentID }

    func start() {
        guard consumeTask == nil else { return }
        let stream = room.start()
        consumeTask = Task { [weak self] in
            for await event in stream {
                await self?.handle(event)
            }
        }
    }

    func stop() {
        holdTask?.cancel()
        holdTask = nil
        _ = hold.end()
        consumeTask?.cancel()
        translationTask?.cancel()
        translationQueue = []
        consumeTask = nil
        Task { await room.stop() }
    }

    /// Sends a chat that is already running, as it stands, to a screen that starts showing it: the Chats tab moves
    /// one chat between screens without reconnecting it.
    func replay() {
        if !moderation.isEmpty { moderationSubject.send(moderation) }
        if let lastConnection { connectionSubject.send(lastConnection) }
        if let lastRoomState { roomStateSubject.send(lastRoomState) }
        if let lastCatalog { catalogSubject.send(lastCatalog) }
        Task {
            if let snapshot = await store.replaySnapshot() {
                snapshotSubject.send(snapshot)
            }
        }
    }

    /// Leaves whatever its page was showing for the live chat, as the page goes and the chat runs on without it.
    func settle() {
        replyParentID = nil
        Task { await store.settle() }
    }

    func setPaused(_ paused: Bool) {
        Task {
            if let snapshot = await store.setPaused(paused) {
                snapshotSubject.send(snapshot)
            }
        }
    }

    func wake() {
        Task { await room.wake() }
    }

    func setPlayback(seconds: TimeInterval) {
        Task { await room.setPlayback(seconds: seconds) }
    }

    /// Lays the chat out at a new width. A window being resized or a divider dragged reports many widths while a
    /// layout runs; only the latest of those is laid out next, the ones in between are skipped.
    func updateWidth(_ width: CGFloat) {
        pendingWidth = width
        guard widthTask == nil else { return }
        widthTask = Task { [weak self] in
            guard let self else { return }
            while let width = self.pendingWidth {
                self.pendingWidth = nil
                if let snapshot = await self.store.updateWidth(width) {
                    self.snapshotSubject.send(snapshot)
                }
            }
            self.widthTask = nil
        }
    }

    /// Deletions and timeouts arrive in waves while moderators purge a raid; the chat is redrawn once per wave.
    private func sendModerationSnapshotSoon() {
        guard moderationSnapshotTask == nil else { return }
        moderationSnapshotTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self else { return }
            self.moderationSnapshotTask = nil
            self.snapshotSubject.send(await self.store.snapshot())
        }
    }

    /// Marks messages the streamer read aloud, now that the viewer has heard them.
    func markReadAloud(_ moments: [String: ReadAloud]) {
        Task { [weak self] in
            guard let self, let snapshot = await self.store.setReadAloud(moments) else { return }
            self.snapshotSubject.send(snapshot)
        }
    }

    /// Gives every message read aloud so far another sign, as the viewer picks one.
    func setReadAloudMark(_ mark: SubtitleLook.Mark) {
        Task { [weak self] in
            guard let self, let snapshot = await self.store.setReadAloudMark(mark) else { return }
            self.snapshotSubject.send(snapshot)
        }
    }

    func setReply(parentID: String?) {
        replyParentID = parentID
    }

    /// Sends a message, as a reply when one is set. A reply the viewer switched to while this message travelled stays
    /// set for their next message.
    func send(_ text: String) async throws -> SendResult {
        let parent = replyParentID
        let result = try await room.send(text, replyParentID: parent)
        if result.isSent, replyParentID == parent {
            replyParentID = nil
        }
        return result
    }

    func search(_ query: String) {
        Task {
            let snapshot = await store.search(query)
            snapshotSubject.send(snapshot)
        }
    }

    private func handle(_ event: ChatRoomEvent) async {
        switch event {
        case .catalog(let catalog, let badges):
            await store.setCatalogs(catalog: catalog, badges: badges)
            lastCatalog = catalog
            badgeCatalog = badges
            catalogSubject.send(catalog)
        case .messages(let messages):
            await show(hold.take(messages, now: Date()))
        case .backfill(let messages):
            presence.record(messages)
            if let snapshot = await store.merge(messages) {
                snapshotSubject.send(snapshot)
            }
        case .delete(let messageID):
            hold.drop { $0.id == messageID }
            if await store.applyModeration(.deleted, messageID: messageID) != nil {
                sendModerationSnapshotSoon()
            }
        case .clearUser(let userID):
            hold.drop { $0.author.id == userID }
            if await store.clearUser(userID) != nil {
                sendModerationSnapshotSoon()
            }
        case .clearChat:
            hold.drop { _ in true }
            if let snapshot = await store.clearChat() {
                snapshotSubject.send(snapshot)
            }
        case .roomState(let state):
            lastRoomState = state
            roomStateSubject.send(state)
        case .connection(let status):
            lastConnection = status
            connectionSubject.send(status)
        case .notice(let notice):
            noticeSubject.send(notice)
        case .moderation(let event):
            await handle(event)
        }
    }

    private func show(_ messages: [ChatMessage]) async {
        guard !messages.isEmpty else { return }
        arrivalsSubject.send(messages)
        presence.record(messages)
        if let (snapshot, activity) = await store.append(messages) {
            snapshotSubject.send(snapshot)
            if activity.added > 0 { activitySubject.send(activity) }
        }
        #if os(iOS)
        translateArrivals(messages)
        #endif
    }

    /// Keeps chat in step with the picture on a TV that plays `latency` seconds behind live, and runs it free again for nil.
    func keepStep(withTVAt latency: TimeInterval?) {
        guard let latency else { return runFree() }
        hold.follow(latency: latency)
        guard holdTask == nil, hold.wait > 0 else { return }
        noticeSubject.send(SystemNotice(text: String(localized: "Chat now waits for the picture on your TV.")))
        holdTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                await self.show(self.hold.release(now: Date()))
            }
        }
    }

    private func runFree() {
        guard let task = holdTask else { return }
        task.cancel()
        holdTask = nil
        let rest = hold.end()
        Task { await show(rest) }
    }

    private static let logCap = 300

    private func handle(_ event: ModerationEvent) async {
        switch event {
        case .held(let held):
            guard !moderation.held.contains(where: { $0.id == held.id }) else { return }
            moderation.held.insert(held, at: 0)
        case .heldResolved(let messageID, _, _):
            moderation.held.removeAll { $0.id == messageID }
        case .unbanRequest(let request):
            guard !moderation.requests.contains(where: { $0.id == request.id }) else { return }
            moderation.requests.insert(request, at: 0)
        case .action(let entry):
            moderation.log.insert(entry, at: 0)
            if moderation.log.count > Self.logCap { moderation.log.removeLast(moderation.log.count - Self.logCap) }
            if entry.action.hasSuffix("unban_request") {
                moderation.requests.removeAll { $0.user.displayName == entry.target || $0.user.login == entry.target?.lowercased() }
            }
            if let (snapshot, _) = await store.append([entry.chatRow(channelID: await room.channelID)]) {
                snapshotSubject.send(snapshot)
            }
        }
        moderationSubject.send(moderation)
    }
}

extension ChatViewModel {
    struct PendingTranslation: Sendable {
        let messageID: String
        let text: String
        let source: Locale.Language
    }
}

#if os(iOS)
extension ChatViewModel {

    /// How many foreign messages may wait for the translator before the oldest are let go: in a chat faster than the
    /// models, the ones on screen now matter and the ones that scrolled away do not.
    private static let translationBacklog = 24

    /// Translates the message the viewer chose and puts the translation under it, or says why it could not.
    func translate(_ message: ChatMessage, presenter: UIViewController?) {
        guard let text = TranslatableText.of(message, catalog: catalog) else {
            noticeSubject.send(SystemNotice(text: String(localized: "There are no words to translate in that message.")))
            return
        }
        Task { [weak self] in
            let translator = ChatTranslator.shared
            let outcome = await translator.translate(text, presenter: presenter)
            guard let self else { return }
            switch outcome {
            case .translated(let translation):
                Haptics.selection()
                if let snapshot = await self.store.setTranslations([message.id: translation]) {
                    self.snapshotSubject.send(snapshot)
                }
            case .sameLanguage:
                self.noticeSubject.send(SystemNotice(text: String(localized: "That message is already in your language.")))
            case .needsDownload:
                self.noticeSubject.send(SystemNotice(text: String(localized: "Download the language in Settings › Apps › Translate to translate it.")))
            case .unsupported:
                self.noticeSubject.send(SystemNotice(text: String(localized: "This device can't translate that language yet.")))
            case .failed:
                self.noticeSubject.send(SystemNotice(text: String(localized: "That message couldn't be translated.")))
            }
        }
    }

    /// Takes a translation away and leaves the message as it was written.
    func showOriginal(_ message: ChatMessage) {
        Task { [weak self] in
            guard let self, let snapshot = await self.store.setTranslations([message.id: nil]) else { return }
            self.snapshotSubject.send(snapshot)
        }
    }

    /// With Translate Chat on, sorts each batch off the main thread for messages written in another language, and
    /// queues those whose languages are on the device.
    fileprivate func translateArrivals(_ messages: [ChatMessage]) {
        guard ChatTranslator.isSupported, settings.current.translateChatEnabled else { return }
        let catalog = self.catalog
        let target = ChatTranslator.shared.target
        Task.detached(priority: .utility) { [weak self] in
            let found = messages.compactMap { message -> PendingTranslation? in
                guard let text = TranslatableText.of(message, catalog: catalog),
                      let source = ChatTranslator.foreignLanguage(of: text, target: target) else { return nil }
                return PendingTranslation(messageID: message.id, text: text, source: source)
            }
            guard !found.isEmpty else { return }
            await self?.enqueueTranslations(found)
        }
    }

    private func enqueueTranslations(_ found: [PendingTranslation]) {
        translationQueue.append(contentsOf: found)
        if translationQueue.count > Self.translationBacklog {
            translationQueue.removeFirst(translationQueue.count - Self.translationBacklog)
        }
        guard translationTask == nil else { return }
        translationTask = Task { [weak self] in
            await self?.drainTranslations()
            self?.translationTask = nil
        }
    }

    /// Works through the queue one message at a time and hands the list what is done at most every 0.4 s, so a
    /// translating chat redraws no more often than the chat itself.
    private func drainTranslations() async {
        var done: [String: String?] = [:]
        var lastFlush = Date()
        while !translationQueue.isEmpty, !Task.isCancelled {
            let next = translationQueue.removeFirst()
            if let translation = await ChatTranslator.shared.translate(next.text, from: next.source) {
                done[next.messageID] = translation
            }
            if !done.isEmpty, translationQueue.isEmpty || Date().timeIntervalSince(lastFlush) > 0.4 {
                if let snapshot = await store.setTranslations(done) { snapshotSubject.send(snapshot) }
                done = [:]
                lastFlush = Date()
            }
        }
    }
}

#endif
