import Foundation
import GRDB
import EmbrCore

/// A row of the Favorites list. The table was created in v1 for joined chat rooms and never
/// used; Favorites adopted it as-is so the shipped migration stays untouched.
nonisolated struct JoinedChannelRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var broadcasterID: String
    var login: String
    var displayName: String
    var addedAt: Date

    static let databaseTableName = "joinedChannel"

    enum Columns {
        static let broadcasterID = Column("broadcasterID")
        static let login = Column("login")
        static let displayName = Column("displayName")
        static let addedAt = Column("addedAt")
    }
}

nonisolated struct RecentEmoteRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var name: String
    var provider: String
    var usedAt: Date

    static let databaseTableName = "recentEmote"

    enum Columns {
        static let name = Column("name")
        static let provider = Column("provider")
        static let usedAt = Column("usedAt")
    }
}

nonisolated struct BlockedUserRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var userID: String
    var login: String

    static let databaseTableName = "blockedUser"

    enum Columns {
        static let userID = Column("userID")
        static let login = Column("login")
    }
}

nonisolated struct CustomCommandRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var trigger: String
    var expansion: String

    static let databaseTableName = "customCommand"

    enum Columns {
        static let trigger = Column("trigger")
        static let expansion = Column("expansion")
    }
}

nonisolated struct AccountRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var userID: String
    var login: String
    var displayName: String

    static let databaseTableName = "account"

    enum Columns {
        static let userID = Column("userID")
        static let login = Column("login")
        static let displayName = Column("displayName")
    }
}

/// A clip the viewer has been shown. The tape never plays one twice, so this table is what keeps the
/// feed from repeating itself across launches.
nonisolated struct ClipSeenRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var clipID: String
    var broadcasterID: String
    var firstSeen: Date
    var watched: Double
    var completed: Bool

    static let databaseTableName = "clipSeen"

    enum Columns {
        static let clipID = Column("clipID")
        static let broadcasterID = Column("broadcasterID")
        static let firstSeen = Column("firstSeen")
        static let watched = Column("watched")
        static let completed = Column("completed")
    }
}

/// When a followed channel was last asked for clips and how far back that ask reached, so a sweep
/// spends its twenty requests on the channels that have waited longest and the stored pool knows
/// which earlier clips it is still missing.
nonisolated struct ClipSweepRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var broadcasterID: String
    var sweptAt: Date
    /// The oldest clip creation date the sweep asked for. Rows written before the pool existed have
    /// none, because nothing says how far back those sweeps looked.
    var sweptSince: Date? = nil

    static let databaseTableName = "clipSweep"

    enum Columns {
        static let broadcasterID = Column("broadcasterID")
        static let sweptAt = Column("sweptAt")
        static let sweptSince = Column("sweptSince")
    }
}

/// A clip the sweep has fetched, kept between launches so the Clips room opens with content and
/// never asks Twitch again for a clip it already has.
nonisolated struct ClipRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var broadcasterID: String
    var broadcasterName: String
    var creatorName: String
    var title: String
    var gameID: String
    var viewCount: Int
    var createdAt: Date
    var thumbnailURL: String?
    var duration: Double
    var url: String?

    static let databaseTableName = "clip"

    enum Columns {
        static let id = Column("id")
        static let broadcasterID = Column("broadcasterID")
        static let broadcasterName = Column("broadcasterName")
        static let creatorName = Column("creatorName")
        static let title = Column("title")
        static let gameID = Column("gameID")
        static let viewCount = Column("viewCount")
        static let createdAt = Column("createdAt")
        static let thumbnailURL = Column("thumbnailURL")
        static let duration = Column("duration")
        static let url = Column("url")
    }

    init(clip: Clip) {
        id = clip.id
        broadcasterID = clip.broadcasterID
        broadcasterName = clip.broadcasterName
        creatorName = clip.creatorName
        title = clip.title
        gameID = clip.gameID
        viewCount = clip.viewCount
        createdAt = clip.createdAt
        thumbnailURL = clip.thumbnailURL?.absoluteString
        duration = clip.duration
        url = clip.url?.absoluteString
    }

    /// The clip as Twitch reported it. A stored address that no longer parses comes back nil, which
    /// every reader treats the same as a clip Twitch never gave one for.
    var clip: Clip {
        Clip(
            id: id,
            broadcasterID: broadcasterID,
            broadcasterName: broadcasterName,
            creatorName: creatorName,
            title: title,
            gameID: gameID,
            viewCount: viewCount,
            createdAt: createdAt,
            thumbnailURL: thumbnailURL.flatMap(URL.init(string:)),
            duration: duration,
            url: url.flatMap(URL.init(string:))
        )
    }
}

/// One kept activity entry of a channel the signed-in streamer owns.
nonisolated struct ActivityRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var channelID: String
    var kind: String
    var at: Date
    var userID: String?
    var userName: String
    var userLogin: String?
    var amount: Int
    var tier: Int
    var isPrime: Bool
    var message: String
    var detail: String
    var currency: String
    var decimals: Int
    var thanked: Bool

    static let databaseTableName = "activity"

    enum Columns {
        static let id = Column("id")
        static let channelID = Column("channelID")
        static let at = Column("at")
        static let thanked = Column("thanked")
    }

    init(entry: ActivityEntry) {
        id = entry.id
        channelID = entry.channelID
        kind = entry.kind.rawValue
        at = entry.at
        userID = entry.userID
        userName = entry.userName
        userLogin = entry.userLogin
        amount = entry.amount
        tier = entry.tier
        isPrime = entry.isPrime
        message = entry.message
        detail = entry.detail
        currency = entry.currency
        decimals = entry.decimals
        thanked = entry.thanked
    }

    var entry: ActivityEntry {
        ActivityEntry(
            id: id, channelID: channelID, kind: ActivityEntry.Kind(rawValue: kind) ?? .follow, at: at, userID: userID,
            userName: userName, userLogin: userLogin, amount: amount, tier: tier, isPrime: isPrime, message: message,
            detail: detail, currency: currency, decimals: decimals, thanked: thanked
        )
    }
}

/// One stream of a channel, as the activity page divides its history.
nonisolated struct ActivityStreamRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var channelID: String
    var startedAt: Date
    var endedAt: Date?

    static let databaseTableName = "activityStream"

    enum Columns {
        static let channelID = Column("channelID")
        static let startedAt = Column("startedAt")
        static let endedAt = Column("endedAt")
    }

    var stream: ActivityStream { ActivityStream(startedAt: startedAt, endedAt: endedAt) }
}

nonisolated struct LiveAlertRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var kind: String
    var channelID: String
    var login: String
    var name: String
    var streamID: String
    var title: String
    var gameName: String
    var previousGameName: String
    var startedAt: Date
    var at: Date
    var viewerCount: Int
    var thumbnailURLTemplate: String
    var read: Bool
    var extra: String

    static let databaseTableName = "liveAlert"

    enum Columns {
        static let id = Column("id")
        static let at = Column("at")
        static let read = Column("read")
    }

    init(alert: LiveAlert, read: Bool) {
        id = alert.id
        kind = alert.kind.rawValue
        channelID = alert.channelID
        login = alert.login
        name = alert.name
        streamID = alert.streamID
        title = alert.title
        gameName = alert.gameName
        previousGameName = alert.previousGameName
        startedAt = alert.startedAt
        at = alert.at
        viewerCount = alert.viewerCount
        thumbnailURLTemplate = alert.thumbnailURLTemplate
        self.read = read
        extra = alert.extra == .none ? "" : (try? JSONEncoder().encode(alert.extra)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    var alert: LiveAlert {
        LiveAlert(
            id: id,
            kind: LiveAlert.Kind(rawValue: kind) ?? .live,
            channelID: channelID,
            login: login,
            name: name,
            streamID: streamID,
            title: title,
            gameName: gameName,
            previousGameName: previousGameName,
            startedAt: startedAt,
            at: at,
            viewerCount: viewerCount,
            thumbnailURLTemplate: thumbnailURLTemplate,
            extra: (try? JSONDecoder().decode(LiveAlert.Extra.self, from: Data(extra.utf8))) ?? .none
        )
    }
}

nonisolated struct WhisperRecord: Codable, Equatable, FetchableRecord, PersistableRecord {
    var id: String
    var partnerID: String
    var partnerLogin: String
    var partnerName: String
    var text: String
    var at: Date
    var isOutgoing: Bool

    static let databaseTableName = "whisper"
    static let limit = 500
    static let keep: TimeInterval = 30 * 86_400

    enum Columns {
        static let at = Column("at")
    }

    init(_ whisper: Whisper) {
        id = whisper.id
        partnerID = whisper.partner.id
        partnerLogin = whisper.partner.login
        partnerName = whisper.partner.name
        text = whisper.text
        at = whisper.at
        isOutgoing = whisper.isOutgoing
    }

    var whisper: Whisper {
        Whisper(id: id, partner: ActivityChannel(id: partnerID, login: partnerLogin, name: partnerName), text: text, at: at, isOutgoing: isOutgoing)
    }
}
