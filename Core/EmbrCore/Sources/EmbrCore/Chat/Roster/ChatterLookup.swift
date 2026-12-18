import Foundation

/// How long a chatter has followed and subscribed to a channel, as IVR's public API reads it from Twitch. Twitch
/// shows this on its own viewer card but gives it to no API a viewer can call.
public struct ChatterTenure: Sendable, Equatable {
    public let followedAt: Date?
    public let subscribedMonths: Int?
    public let streakMonths: Int?
    /// "1", "2" or "3" while they are subscribed.
    public let tier: String?
    public let isGift: Bool
    /// The chatter hides their subscription, so only the follow can be shown.
    public let isHidden: Bool

    public init(followedAt: Date?, subscribedMonths: Int?, streakMonths: Int?, tier: String?, isGift: Bool, isHidden: Bool) {
        self.followedAt = followedAt
        self.subscribedMonths = subscribedMonths
        self.streakMonths = streakMonths
        self.tier = tier
        self.isGift = isGift
        self.isHidden = isHidden
    }
}

/// A month of a chatter's logged messages in a channel.
public struct ChatLogMonth: Sendable, Equatable, Comparable, Hashable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public static func < (lhs: ChatLogMonth, rhs: ChatLogMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

/// The free public services a chatter's card reads, besides Twitch: IVR's API (api.ivr.fi) for follow and
/// subscription age and a channel's chatter count, and IVR's chat logs (logs.ivr.fi, the open-source rustlog) for
/// what someone said in a channel before this chat opened. Both take a login and no key. Logs exist only for the
/// channels the service logs, and anyone can opt out of them there.
public enum ChatterLookup {
    public static let ivrBaseURL = URL(string: "https://api.ivr.fi/v2/twitch")!
    public static let logsBaseURL = URL(string: "https://logs.ivr.fi")!

    public static func tenureURL(user: String, channel: String) -> URL? {
        guard let user = login(user), let channel = login(channel) else { return nil }
        return ivrBaseURL.appending(path: "subage").appending(path: user).appending(path: channel)
    }

    public static func channelURL(channel: String) -> URL? {
        guard let channel = login(channel) else { return nil }
        var components = URLComponents(url: ivrBaseURL.appending(path: "user"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "login", value: channel)]
        return components?.url
    }

    public static func logMonthsURL(user: String, channel: String) -> URL? {
        guard let user = login(user), let channel = login(channel) else { return nil }
        var components = URLComponents(url: logsBaseURL.appending(path: "list"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "channel", value: channel), URLQueryItem(name: "user", value: user)]
        return components?.url
    }

    public static func logURL(user: String, channel: String, month: ChatLogMonth) -> URL? {
        guard let user = login(user), let channel = login(channel) else { return nil }
        var components = URLComponents(
            url: logsBaseURL.appending(path: "channel/\(channel)/user/\(user)/\(month.year)/\(month.month)"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [URLQueryItem(name: "json", value: "1")]
        return components?.url
    }

    /// A Twitch login as these services take it, or nil for anything that is not one, so a name can never reach
    /// another path.
    public static func login(_ value: String) -> String? {
        let lowered = value.lowercased()
        return ChatterInsight.isLogin(lowered) ? lowered : nil
    }

    public static func tenure(fromJSON data: Data) -> ChatterTenure? {
        guard let payload = try? decoder.decode(SubagePayload.self, from: data) else { return nil }
        let subscribed = payload.meta != nil
        return ChatterTenure(
            followedAt: payload.followedAt,
            subscribedMonths: payload.cumulative?.months.flatMap { $0 > 0 ? $0 : nil },
            streakMonths: subscribed ? payload.streak?.months.flatMap { $0 > 0 ? $0 : nil } : nil,
            tier: payload.meta?.tier,
            isGift: payload.meta?.type == "gift",
            isHidden: payload.statusHidden ?? false
        )
    }

    /// The number of people connected to a channel's chat, lurkers included, which IVR reads from Twitch. Nil when
    /// the channel is unknown.
    public static func chatterCount(fromJSON data: Data) -> Int? {
        guard let users = try? decoder.decode([ChannelPayload].self, from: data) else { return nil }
        return users.first?.chatterCount
    }

    /// The logged months, newest first. An unlogged channel or a chatter with no lines gives none.
    public static func logMonths(fromJSON data: Data) -> [ChatLogMonth] {
        guard let payload = try? decoder.decode(LogListPayload.self, from: data) else { return [] }
        return payload.availableLogs
            .compactMap { entry in
                guard let year = Int(entry.year), let month = Int(entry.month), (1...12).contains(month) else { return nil }
                return ChatLogMonth(year: year, month: month)
            }
            .sorted(by: >)
    }

    /// A month of logged lines as chat messages, oldest first, read by the same IRC parser as live chat so they draw
    /// with their emotes and badges.
    public static func logMessages(fromJSON data: Data, channelID: String) -> [ChatMessage] {
        guard let payload = try? decoder.decode(LogPayload.self, from: data) else { return [] }
        return RecentMessagesParser.messages(fromLines: payload.messages.compactMap(\.raw), channelID: channelID)
            .sorted { $0.timestamp < $1.timestamp }
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = fractionalDate.date(from: value) ?? plainDate.date(from: value) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable date \(value)")
        }
        return decoder
    }()

    nonisolated(unsafe) private static let fractionalDate: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    nonisolated(unsafe) private static let plainDate = ISO8601DateFormatter()

    private struct SubagePayload: Decodable {
        struct Span: Decodable {
            let months: Int?
        }

        struct Meta: Decodable {
            let type: String?
            let tier: String?
        }

        let statusHidden: Bool?
        let followedAt: Date?
        let streak: Span?
        let cumulative: Span?
        let meta: Meta?
    }

    private struct ChannelPayload: Decodable {
        let chatterCount: Int?
    }

    private struct LogListPayload: Decodable {
        struct Entry: Decodable {
            let year: String
            let month: String
        }

        let availableLogs: [Entry]
    }

    private struct LogPayload: Decodable {
        struct Line: Decodable {
            let raw: String?
        }

        let messages: [Line]
    }
}
