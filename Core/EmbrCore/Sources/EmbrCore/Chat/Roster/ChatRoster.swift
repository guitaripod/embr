import Foundation

/// Where a chatter stands in the channel, read from the badges on their latest message. The order is the order the
/// list of who is in chat shows them in.
public enum ChatterRole: Int, Sendable, Comparable, CaseIterable, Hashable {
    case broadcaster
    case staff
    case moderator
    case vip
    case subscriber
    case viewer
    case bot

    public static func < (lhs: ChatterRole, rhs: ChatterRole) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Chat bots that answer commands and post alerts. They talk a lot and are rarely who a viewer is looking for, so
    /// they go last.
    public static let knownBots: Set<String> = [
        "nightbot", "streamelements", "moobot", "fossabot", "streamlabs", "sery_bot", "wizebot", "soundalerts",
        "kofistreambot", "botrixoficial", "pokemoncommunitygame", "blerp", "deepbot", "coebot", "phantombot",
        "stay_hydrated_bot", "commanderroot", "own3d", "tangiabot", "frostytoolsdotcom", "streamstickers",
        "creatisbot", "playwithviewersbot", "lumiastream", "mixitupbot",
    ]

    public static func of(login: String, badges: [MessageBadge]) -> ChatterRole {
        let sets = Set(badges.map(\.setID))
        if sets.contains("broadcaster") { return .broadcaster }
        if ChatterRole.knownBots.contains(login.lowercased()) || sets.contains("bot-badge") { return .bot }
        if !sets.isDisjoint(with: ["staff", "admin", "global_mod"]) { return .staff }
        if !sets.isDisjoint(with: ["moderator", "lead_moderator"]) { return .moderator }
        if sets.contains("vip") { return .vip }
        if !sets.isDisjoint(with: ["subscriber", "founder"]) { return .subscriber }
        return .viewer
    }
}

/// One person seen in a chat since it opened, including the messages it backfilled.
public struct Chatter: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public var user: ChatUser
    public var role: ChatterRole
    public var badges: [MessageBadge]
    public var messageCount: Int
    public var firstSeen: Date
    public var lastSeen: Date
    public var subscriberMonths: Int?
    /// They said their first words ever in this channel while the chat was open.
    public var isFirstTimeChatter: Bool
    /// What they said last, as plain text, cut at ``lastMessageLimit`` characters.
    public var lastMessage: String?
    /// The bits they cheered since the chat opened.
    public var bits: Int

    public static let lastMessageLimit = 160

    public init(
        user: ChatUser,
        role: ChatterRole,
        badges: [MessageBadge] = [],
        messageCount: Int,
        firstSeen: Date,
        lastSeen: Date,
        subscriberMonths: Int? = nil,
        isFirstTimeChatter: Bool = false,
        lastMessage: String? = nil,
        bits: Int = 0
    ) {
        self.id = Chatter.key(for: user)
        self.user = user
        self.role = role
        self.badges = badges
        self.messageCount = messageCount
        self.firstSeen = firstSeen
        self.lastSeen = lastSeen
        self.subscriberMonths = subscriberMonths
        self.isFirstTimeChatter = isFirstTimeChatter
        self.lastMessage = lastMessage
        self.bits = bits
    }

    public static func key(for user: ChatUser) -> String {
        user.id.isEmpty ? "login:" + user.login.lowercased() : user.id
    }
}

/// Chatters of one role, most recently active first.
public struct ChatterSection: Sendable, Equatable, Hashable {
    public let role: ChatterRole
    public let chatters: [Chatter]

    public init(role: ChatterRole, chatters: [Chatter]) {
        self.role = role
        self.chatters = chatters
    }
}

/// Everyone who has spoken in a chat since it opened, kept apart from the message buffer so trimming old messages
/// does not forget who was there. It holds at most `capacity` people and lets the longest quiet go first.
public struct ChatRoster: Sendable, Equatable {
    public let capacity: Int
    private var chatters: [String: Chatter] = [:]

    public init(capacity: Int = 5000) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { chatters.count }

    public func chatter(for user: ChatUser) -> Chatter? {
        chatters[Chatter.key(for: user)]
    }

    public mutating func record(_ messages: some Sequence<ChatMessage>) {
        for message in messages {
            record(message)
        }
        evictIfNeeded()
    }

    public mutating func remove(userID: String) {
        chatters.removeValue(forKey: userID)
    }

    public mutating func removeAll() {
        chatters.removeAll()
    }

    /// The chatters whose name matches the query, grouped by role in the order the list shows them. A chatter seen
    /// before `activeSince` is left out when it is given.
    public func sections(matching query: String = "", activeSince: Date? = nil) -> [ChatterSection] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let needle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        var grouped: [ChatterRole: [Chatter]] = [:]
        for chatter in chatters.values {
            if let activeSince, chatter.lastSeen < activeSince { continue }
            if !needle.isEmpty,
               !chatter.user.login.lowercased().contains(needle),
               !chatter.user.displayName.lowercased().contains(needle) { continue }
            grouped[chatter.role, default: []].append(chatter)
        }
        return ChatterRole.allCases.compactMap { role in
            guard let members = grouped[role], !members.isEmpty else { return nil }
            return ChatterSection(role: role, chatters: members.sorted(by: Self.mostRecentFirst))
        }
    }

    /// The people who have said the most since the chat opened, most first, in one pass over the roster. Bots and
    /// those who only sent notices are left out; a tie goes to whoever arrived first, so the list holds still while
    /// counts are level.
    public func topTalkers(_ limit: Int) -> [Chatter] {
        guard limit > 0 else { return [] }
        var top: [Chatter] = []
        top.reserveCapacity(limit + 1)
        for chatter in chatters.values where chatter.role != .bot && chatter.messageCount > 0 {
            if top.count == limit, let last = top.last, !Self.talksMore(chatter, than: last) { continue }
            let index = top.firstIndex { Self.talksMore(chatter, than: $0) } ?? top.endIndex
            top.insert(chatter, at: index)
            if top.count > limit { top.removeLast() }
        }
        return top
    }

    private static func talksMore(_ lhs: Chatter, than rhs: Chatter) -> Bool {
        if lhs.messageCount != rhs.messageCount { return lhs.messageCount > rhs.messageCount }
        if lhs.firstSeen != rhs.firstSeen { return lhs.firstSeen < rhs.firstSeen }
        return lhs.user.login < rhs.user.login
    }

    private static func mostRecentFirst(_ lhs: Chatter, _ rhs: Chatter) -> Bool {
        if lhs.lastSeen != rhs.lastSeen { return lhs.lastSeen > rhs.lastSeen }
        return lhs.user.login < rhs.user.login
    }

    private mutating func record(_ message: ChatMessage) {
        let author = message.author
        guard !author.login.isEmpty else { return }
        let key = Chatter.key(for: author)
        let spoke = message.notice == nil
        let months = Self.subscriberMonths(message.badges)
        let role = ChatterRole.of(login: author.login, badges: message.badges)
        let said = spoke ? Self.line(of: message) : nil
        let cheered = max(message.bits ?? 0, 0)
        guard var chatter = chatters[key] else {
            chatters[key] = Chatter(
                user: author,
                role: role,
                badges: message.badges,
                messageCount: spoke ? 1 : 0,
                firstSeen: message.timestamp,
                lastSeen: message.timestamp,
                subscriberMonths: months,
                isFirstTimeChatter: message.messageType == .userIntro,
                lastMessage: said,
                bits: cheered
            )
            return
        }
        if spoke { chatter.messageCount += 1 }
        chatter.bits += cheered
        chatter.firstSeen = min(chatter.firstSeen, message.timestamp)
        if message.timestamp >= chatter.lastSeen {
            chatter.lastSeen = message.timestamp
            chatter.user = author
            if !message.badges.isEmpty || spoke {
                chatter.role = role
                chatter.badges = message.badges
            }
            chatter.subscriberMonths = months ?? chatter.subscriberMonths
            if let said { chatter.lastMessage = said }
        }
        if message.messageType == .userIntro { chatter.isFirstTimeChatter = true }
        chatters[key] = chatter
    }

    /// A message's words on one line, or nil when it said nothing to show.
    private static func line(of message: ChatMessage) -> String? {
        let text = message.plainText
            .components(separatedBy: .newlines)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return text.count > Chatter.lastMessageLimit ? String(text.prefix(Chatter.lastMessageLimit)) : text
    }

    private mutating func evictIfNeeded() {
        guard chatters.count > capacity else { return }
        let quietest = chatters.values.sorted { $0.lastSeen < $1.lastSeen }.prefix(chatters.count - capacity)
        for chatter in quietest {
            chatters.removeValue(forKey: chatter.id)
        }
    }

    /// The months a subscriber has subscribed for, which Twitch sends as the subscriber badge's info.
    static func subscriberMonths(_ badges: [MessageBadge]) -> Int? {
        let badge = badges.first { $0.setID == "subscriber" } ?? badges.first { $0.setID == "founder" }
        return badge?.info.flatMap { Int($0) }
    }
}
