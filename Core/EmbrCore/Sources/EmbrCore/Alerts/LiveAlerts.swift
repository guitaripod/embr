import Foundation

/// Something a followed channel did that a viewer may want to hear about: it went live, a favorite moved to another
/// category mid-stream, drew its biggest audience yet, posted a highlight, had a clip take off, added emotes, or a
/// game the viewer's channels play came out.
public nonisolated struct LiveAlert: Codable, Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case live
        case category
        case record
        case video
        case clip
        case emotes
        case release
    }

    /// What a kind carries beyond a stream: the video, clip or game it is about, its pictures (a clip's or video's
    /// thumbnail, the new emotes, a game's cover), a count (views, emotes, channels) and where it leads.
    public nonisolated struct Extra: Codable, Sendable, Equatable, Hashable {
        public var itemID: String
        public var imageURLs: [String]
        public var count: Int
        public var url: String

        public init(itemID: String = "", imageURLs: [String] = [], count: Int = 0, url: String = "") {
            self.itemID = itemID
            self.imageURLs = imageURLs
            self.count = count
            self.url = url
        }

        public static let none = Extra()
    }

    public let id: String
    public let kind: Kind
    public let channelID: String
    public let login: String
    public let name: String
    public let streamID: String
    public let title: String
    public let gameName: String
    public let previousGameName: String
    public let startedAt: Date
    public let at: Date
    public let viewerCount: Int
    public let thumbnailURLTemplate: String
    public let extra: Extra

    public init(
        id: String,
        kind: Kind,
        channelID: String,
        login: String,
        name: String,
        streamID: String,
        title: String,
        gameName: String,
        previousGameName: String = "",
        startedAt: Date,
        at: Date,
        viewerCount: Int,
        thumbnailURLTemplate: String,
        extra: Extra = .none
    ) {
        self.id = id
        self.kind = kind
        self.channelID = channelID
        self.login = login
        self.name = name
        self.streamID = streamID
        self.title = title
        self.gameName = gameName
        self.previousGameName = previousGameName
        self.startedAt = startedAt
        self.at = at
        self.viewerCount = viewerCount
        self.thumbnailURLTemplate = thumbnailURLTemplate
        self.extra = extra
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(Kind.self, forKey: .kind)
        channelID = try container.decode(String.self, forKey: .channelID)
        login = try container.decode(String.self, forKey: .login)
        name = try container.decode(String.self, forKey: .name)
        streamID = try container.decode(String.self, forKey: .streamID)
        title = try container.decode(String.self, forKey: .title)
        gameName = try container.decode(String.self, forKey: .gameName)
        previousGameName = try container.decode(String.self, forKey: .previousGameName)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        at = try container.decode(Date.self, forKey: .at)
        viewerCount = try container.decode(Int.self, forKey: .viewerCount)
        thumbnailURLTemplate = try container.decode(String.self, forKey: .thumbnailURLTemplate)
        extra = try container.decodeIfPresent(Extra.self, forKey: .extra) ?? .none
    }

    public var displayName: String { name.isEmpty ? login : name }

    public func thumbnailURL(width: Int, height: Int) -> URL? {
        URL(string: thumbnailURLTemplate
            .replacingOccurrences(of: "{width}", with: String(width))
            .replacingOccurrences(of: "{height}", with: String(height)))
    }

    static func live(_ stream: LiveStream) -> LiveAlert {
        LiveAlert(
            id: "live-\(stream.id)",
            kind: .live,
            channelID: stream.userID,
            login: stream.userLogin,
            name: stream.userName,
            streamID: stream.id,
            title: stream.title,
            gameName: stream.gameName,
            startedAt: stream.startedAt,
            at: stream.startedAt,
            viewerCount: stream.viewerCount,
            thumbnailURLTemplate: stream.thumbnailURLTemplate
        )
    }

    static func category(_ stream: LiveStream, from previous: String, at now: Date) -> LiveAlert {
        LiveAlert(
            id: "category-\(stream.id)-\(stream.gameID)-\(Int(now.timeIntervalSince1970))",
            kind: .category,
            channelID: stream.userID,
            login: stream.userLogin,
            name: stream.userName,
            streamID: stream.id,
            title: stream.title,
            gameName: stream.gameName,
            previousGameName: previous,
            startedAt: stream.startedAt,
            at: now,
            viewerCount: stream.viewerCount,
            thumbnailURLTemplate: stream.thumbnailURLTemplate
        )
    }
}

/// Who among the followed channels was live at the last look, kept between launches and background refreshes so
/// each look tells only what changed since the one before.
public nonisolated struct LiveAlertLedger: Codable, Sendable, Equatable {
    public nonisolated struct Sighting: Codable, Sendable, Equatable {
        public let streamID: String
        public let gameID: String
        public let gameName: String
    }

    public var takenAt: Date?
    public var live: [String: Sighting]

    public init(takenAt: Date? = nil, live: [String: Sighting] = [:]) {
        self.takenAt = takenAt
        self.live = live
    }
}

/// Which followed channels a viewer hears about when they have not said for the channel itself: none but the ones
/// they picked (the default), their favorites too, everyone they follow, or nobody at all.
public nonisolated enum LiveAlertMode: String, Codable, Sendable, CaseIterable {
    case picked
    case favorites
    case everyone
    case off
}

/// Turns one look at the followed channels that are live into what happened since the last look.
public nonisolated enum LiveAlertDiff {
    /// A stream already running this long before the last look was live then too, only missing from the page.
    public static let slack: TimeInterval = 10 * 60

    public static func step(
        ledger: LiveAlertLedger,
        live: [LiveStream],
        favorites: Set<String>,
        now: Date
    ) -> (ledger: LiveAlertLedger, alerts: [LiveAlert]) {
        let next = LiveAlertLedger(
            takenAt: now,
            live: Dictionary(live.map { ($0.userID, LiveAlertLedger.Sighting(streamID: $0.id, gameID: $0.gameID, gameName: $0.gameName)) }, uniquingKeysWith: { first, _ in first })
        )
        guard let takenAt = ledger.takenAt else { return (next, []) }
        var alerts: [LiveAlert] = []
        for stream in live {
            guard let previous = ledger.live[stream.userID] else {
                if stream.startedAt >= takenAt.addingTimeInterval(-slack) { alerts.append(.live(stream)) }
                continue
            }
            if previous.streamID != stream.id {
                alerts.append(.live(stream))
            } else if favorites.contains(stream.userID), !previous.gameID.isEmpty, !stream.gameID.isEmpty, previous.gameID != stream.gameID {
                alerts.append(.category(stream, from: previous.gameName, at: now))
            }
        }
        return (next, alerts.sorted { $0.at > $1.at })
    }
}

/// What reaches the lock screen from a look's alerts: the channels the viewer hears, nothing that went live so long
/// ago it is news no more, favorites one by one and a crowd folded into one notification.
public nonisolated enum LiveAlertPlan {
    public nonisolated enum Note: Sendable, Equatable {
        case single(LiveAlert)
        case digest([LiveAlert])
    }

    /// A stream that started longer ago than this goes to the inbox only.
    public static let lateness: TimeInterval = 45 * 60
    public static let singles = 3

    /// Whether a channel going live reaches the lock screen: what the viewer said for that channel, otherwise what the
    /// mode says, and nothing at all while alerts are off.
    public static func hears(_ channelID: String, mode: LiveAlertMode, favorites: Set<String>, choices: [String: Bool]) -> Bool {
        guard mode != .off else { return false }
        if let choice = choices[channelID] { return choice }
        switch mode {
        case .picked, .off: return false
        case .favorites: return favorites.contains(channelID)
        case .everyone: return true
        }
    }

    public static func notes(
        for alerts: [LiveAlert],
        mode: LiveAlertMode,
        favorites: Set<String>,
        choices: [String: Bool],
        preferences: NotificationPreferences = .standard,
        now: Date
    ) -> [Note] {
        let heard = alerts.filter { alert in
            guard hears(alert.channelID, mode: mode, favorites: favorites, choices: choices) else { return false }
            switch alert.kind {
            case .live: return now.timeIntervalSince(alert.startedAt) <= lateness
            case .category: return preferences.categoryChanges && favorites.contains(alert.channelID)
            case .record, .video, .clip, .emotes, .release: return false
            }
        }
        .sorted { lhs, rhs in
            let left = favorites.contains(lhs.channelID), right = favorites.contains(rhs.channelID)
            if left != right { return left }
            return lhs.viewerCount > rhs.viewerCount
        }
        guard preferences.groupsCrowds, heard.count > singles else { return heard.map(Note.single) }
        let favored = heard.filter { favorites.contains($0.channelID) }.prefix(singles - 1)
        let rest = heard.filter { alert in !favored.contains(alert) }
        return favored.map(Note.single) + (rest.isEmpty ? [] : [.digest(rest)])
    }
}

/// The inbox keeps two weeks of alerts, at most a few hundred, newest first, each once.
public nonisolated enum LiveAlertInbox {
    public static let keep: TimeInterval = 14 * 86_400
    public static let limit = 300

    public static func merge(_ existing: [LiveAlert], _ arrived: [LiveAlert], now: Date) -> [LiveAlert] {
        var seen = Set<String>()
        return (arrived + existing)
            .filter { now.timeIntervalSince($0.at) <= keep && seen.insert($0.id).inserted }
            .sorted { $0.at > $1.at }
            .prefix(limit)
            .map { $0 }
    }
}
