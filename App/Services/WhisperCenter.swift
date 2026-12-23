import UIKit
import Combine
import UserNotifications
import EmbrCore
import MidgarCore

/// The viewer's whispers: while Embr is in front and the viewer has let it read them, one EventSub socket of its own
/// carries `user.whisper.message`; each one is kept for a month, counted until its conversation is opened, and shown
/// as a banner. Replies go out through Helix. Twitch offers no way to read whispers sent before the socket opened.
@MainActor
final class WhisperCenter {
    static let shared = WhisperCenter()
    static let scope = TwitchScopes.manageWhispers
    private static let readKey = "embr.whispers.readThrough"
    private static let endpoint = URL(string: "wss://eventsub.wss.twitch.tv/ws?keepalive_timeout_seconds=30")!

    let changes = PassthroughSubject<Void, Never>()
    private(set) var whispers: [Whisper] = []
    private(set) var isGranted = false
    private(set) var isConnected = false
    /// The conversation on screen, whose arrivals are read as they come and raise no banner.
    var openPartnerID: String?

    private let database: DatabaseManager
    private let auth: AuthControlling
    private let api: TwitchAPIClient
    private let subscriber: EventSubSubscriber
    private let defaults: UserDefaults
    private let socketClient = ChatSocketClient()
    private var socket: ChatSocket?
    private var generation = 0
    private var keepalive: TimeInterval = 30
    private var lastHeard = Date()
    private var watchdog: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var failures = 0
    private var started = false
    #if DEBUG
    private var isPosed = false
    #endif

    init(
        database: DatabaseManager = .shared,
        auth: AuthControlling = AuthService.shared,
        api: TwitchAPIClient = .shared,
        subscriber: EventSubSubscriber = .shared,
        defaults: UserDefaults = .standard
    ) {
        self.database = database
        self.auth = auth
        self.api = api
        self.subscriber = subscriber
        self.defaults = defaults
    }

    var threads: [WhisperThread] { WhisperThread.threads(whispers, readThrough: readThrough) }
    var unread: Int { threads.reduce(0) { $0 + $1.unread } }

    /// Loads the kept whispers and opens the socket whenever the app comes to the front.
    func startAtLaunch() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { _ = Task { await WhisperCenter.shared.connectIfAllowed() } }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WhisperCenter.shared.disconnect() }
        }
        Task {
            await load()
            await connectIfAllowed()
        }
    }

    func load() async {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        whispers = await database.whispers()
        changes.send()
    }

    /// Opens the socket when the signed-in viewer has granted whispers, and says whether they have.
    func connectIfAllowed() async {
        #if DEBUG
        guard !isPosed else { return }
        #endif
        let user = await auth.currentUser()
        let granted = user?.scopes.contains(Self.scope) == true
        if granted != isGranted {
            isGranted = granted
            changes.send()
        }
        guard granted, socket == nil, UIApplication.shared.applicationState != .background else { return }
        open(Self.endpoint)
    }

    func disconnect() {
        retry?.cancel()
        watchdog?.cancel()
        socket?.close()
        socket = nil
        generation += 1
        if isConnected {
            isConnected = false
            changes.send()
        }
    }

    func markRead(_ partnerID: String) {
        guard let latest = whispers.last(where: { $0.partner.id == partnerID && !$0.isOutgoing })?.at else { return }
        var read = readThrough
        guard (read[partnerID] ?? .distantPast) < latest else { return }
        read[partnerID] = latest
        readThrough = read
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: whispers.filter { $0.partner.id == partnerID }.map { "whisper-\($0.id)" })
        changes.send()
    }

    /// Sends a reply and keeps it in the conversation.
    func send(_ text: String, to partner: ActivityChannel) async throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let user = await auth.currentUser() else { return }
        #if DEBUG
        if isPosed {
            whispers.append(Whisper(id: UUID().uuidString, partner: partner, text: trimmed, at: Date(), isOutgoing: true))
            changes.send()
            return
        }
        #endif
        try await api.sendWhisper(fromUserID: user.id, toUserID: partner.id, text: trimmed)
        let whisper = Whisper(id: "out-\(UUID().uuidString)", partner: partner, text: trimmed, at: Date(), isOutgoing: true)
        whispers.append(whisper)
        await database.addWhisper(whisper)
        changes.send()
        MidgarLog.info("whisper sent to \(partner.login)", category: .chat)
    }

    func reset() {
        disconnect()
        whispers = []
        defaults.removeObject(forKey: Self.readKey)
        isGranted = false
        changes.send()
    }

    private var readThrough: [String: Date] {
        get { (defaults.dictionary(forKey: Self.readKey) as? [String: Date]) ?? [:] }
        set { defaults.set(newValue, forKey: Self.readKey) }
    }

    private func open(_ url: URL) {
        socket?.close()
        generation += 1
        let current = generation
        let socket = socketClient.open(url)
        self.socket = socket
        socket.resume()
        Task { await receive(socket, generation: current) }
    }

    private func receive(_ socket: ChatSocket, generation current: Int) async {
        while current == generation {
            do {
                guard let frame = try await socket.receive() else { continue }
                let data: Data
                switch frame {
                case .text(let text): data = Data(text.utf8)
                case .binary(let value): data = value
                }
                await handle(data, generation: current)
            } catch {
                guard current == generation else { return }
                MidgarLog.notice("whispers socket closed: \(error)", category: .eventsub)
                reconnectLater()
                return
            }
        }
    }

    private func handle(_ data: Data, generation current: Int) async {
        guard let message = try? EventSubMessage.decode(data) else { return }
        lastHeard = Date()
        switch message {
        case .welcome(let sessionID, let seconds):
            keepalive = TimeInterval(seconds ?? 30)
            await subscribe(sessionID: sessionID, generation: current)
        case .keepalive:
            break
        case .notification(let type, _, let event) where type == "user.whisper.message":
            guard let whisper = try? Whisper.received(event, at: Date()) else { return }
            await receive(whisper)
        case .notification:
            break
        case .reconnect(let url):
            if let next = URL(string: url) { open(next) }
        case .revocation(let reason, _, _):
            MidgarLog.notice("whispers revoked: \(reason)", category: .eventsub)
            disconnect()
            await connectIfAllowed()
        }
    }

    private func subscribe(sessionID: String, generation current: Int) async {
        guard let user = await auth.currentUser(), let token = try? await auth.validAccessToken() else { return }
        let request = EventSubSubscriptionRequest(
            type: "user.whisper.message",
            condition: ["user_id": user.id],
            transport: .init(sessionID: sessionID)
        )
        let ids = await subscriber.createBestEffort([request], token: token)
        guard current == generation else { return }
        isConnected = !ids.isEmpty
        failures = isConnected ? 0 : failures + 1
        changes.send()
        MidgarLog.info("whispers \(isConnected ? "listening" : "not subscribed")", category: .eventsub)
        if isConnected { startWatchdog(generation: current) } else { reconnectLater() }
    }

    private func receive(_ whisper: Whisper) async {
        guard !whispers.contains(where: { $0.id == whisper.id }) else { return }
        whispers.append(whisper)
        await database.addWhisper(whisper)
        MidgarLog.info("whisper from \(whisper.partner.login)", category: .chat)
        if openPartnerID == whisper.partner.id {
            markRead(whisper.partner.id)
        } else {
            changes.send()
            await banner(for: whisper)
        }
    }

    private func banner(for whisper: Whisper) async {
        guard LiveAlertCenter.shared.preferences.whispers else { return }
        let content = UNMutableNotificationContent()
        content.title = whisper.partner.name
        content.subtitle = String(localized: "Whisper", comment: "Notification subtitle for a whisper received on Twitch")
        content.body = whisper.text
        LiveAlertCenter.shared.applyPreferences(to: content)
        content.threadIdentifier = "whisper.\(whisper.partner.id)"
        content.userInfo = ["whisper": whisper.partner.id]
        let avatar = await NoticeAvatar.pictures(of: [whisper.partner.id], api: api)[whisper.partner.id]
        let dressed = NoticeAvatar.dress(content, senderID: whisper.partner.id, avatar: avatar, stream: nil)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "whisper-\(whisper.id)", content: dressed, trigger: nil))
    }

    /// Opens a new socket when nothing, not even a keepalive, has come for longer than Twitch promised.
    private func startWatchdog(generation current: Int) {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, current == self.generation else { return }
                if Date().timeIntervalSince(self.lastHeard) > self.keepalive + 10 {
                    MidgarLog.notice("whispers socket went quiet", category: .eventsub)
                    self.reconnectLater()
                    return
                }
            }
        }
    }

    private func reconnectLater() {
        disconnect()
        failures += 1
        let wait = min(60.0, pow(2.0, Double(min(failures, 6))))
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            await self?.connectIfAllowed()
        }
    }

    #if DEBUG
    func poseForScreenshot(_ posed: [Whisper], granted: Bool, readThrough: [String: Date]) {
        isPosed = true
        whispers = posed
        isGranted = granted
        isConnected = granted
        self.readThrough = readThrough
        changes.send()
    }
    #endif
}
