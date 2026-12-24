import Foundation

public struct HelixRequestFactory: Sendable {
    public let clientID: String
    public let baseURL: URL

    public init(clientID: String, baseURL: URL = URL(string: "https://api.twitch.tv/helix")!) {
        self.clientID = clientID
        self.baseURL = baseURL
    }

    public func topStreams(first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "streams",
            items: [
                ("type", "live"),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func streamsByGame(gameID: String, first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "streams",
            items: [
                ("type", "live"),
                ("game_id", gameID),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func followedStreams(userID: String, first: Int = 100, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "streams/followed",
            items: [
                ("user_id", userID),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    /// Live streams in any of `gameIDs` (Helix takes up to 100), biggest first.
    public func streamsByGames(_ gameIDs: [String], first: Int = 100, token: String) -> HTTPRequest {
        get("streams", items: [("type", "live"), ("first", String(first))] + gameIDs.prefix(100).map { ("game_id", $0) }, token: token)
    }

    public func gamesByIDs(_ ids: [String], token: String) -> HTTPRequest {
        get("games", items: ids.prefix(100).map { ("id", $0) }, token: token)
    }

    public func gamesByIGDBID(_ igdbID: Int, token: String) -> HTTPRequest {
        get("games", items: [("igdb_id", String(igdbID))], token: token)
    }

    /// The streams of those of `ids` (Helix takes up to 100) that are live. The page size is named because the one
    /// Twitch documents for a request without it is 20, fewer than a search or a list of favorites asks about.
    public func streamsByUserIDs(_ ids: [String], token: String) -> HTTPRequest {
        get("streams", items: [("type", "live"), ("first", "100")] + ids.map { ("user_id", $0) }, token: token)
    }

    public func topGames(first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "games/top",
            items: [
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func searchCategories(query: String, first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "search/categories",
            items: [
                ("query", query),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func searchChannels(query: String, liveOnly: Bool = false, first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "search/channels",
            items: [
                ("query", query),
                ("live_only", liveOnly ? "true" : "false"),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func usersByLogins(_ logins: [String], token: String) -> HTTPRequest {
        get("users", items: logins.map { ("login", $0) }, token: token)
    }

    public func usersByIDs(_ ids: [String], token: String) -> HTTPRequest {
        get("users", items: ids.map { ("id", $0) }, token: token)
    }

    public func channelInformation(broadcasterID: String, token: String) -> HTTPRequest {
        get("channels", items: [("broadcaster_id", broadcasterID)], token: token)
    }

    public func videos(userID: String, first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "videos",
            items: [
                ("user_id", userID),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    /// A channel's clips. `startedAt` and `endedAt` bound when the clips were created; Twitch reads a
    /// missing `endedAt` as one week after `startedAt`, so a longer window names both ends.
    public func clips(
        broadcasterID: String,
        first: Int = 20,
        after: String? = nil,
        startedAt: Date? = nil,
        endedAt: Date? = nil,
        token: String
    ) -> HTTPRequest {
        get(
            "clips",
            items: [
                ("broadcaster_id", broadcasterID),
                ("first", String(first)),
                ("after", after),
                ("started_at", startedAt.map(Self.rfc3339)),
                ("ended_at", endedAt.map(Self.rfc3339))
            ],
            token: token
        )
    }

    static func rfc3339(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    public func followedChannels(userID: String, first: Int = 100, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "channels/followed",
            items: [
                ("user_id", userID),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func schedule(broadcasterID: String, first: Int = 25, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "schedule",
            items: [
                ("broadcaster_id", broadcasterID),
                ("first", String(first)),
                ("after", after)
            ],
            token: token
        )
    }

    public func globalEmotes(token: String) -> HTTPRequest {
        get("chat/emotes/global", items: [], token: token)
    }

    public func channelEmotes(broadcasterID: String, token: String) -> HTTPRequest {
        get("chat/emotes", items: [("broadcaster_id", broadcasterID)], token: token)
    }

    public func globalBadges(token: String) -> HTTPRequest {
        get("chat/badges/global", items: [], token: token)
    }

    /// The name color each user picked for chat; an empty color means they never picked one.
    public func chatColors(userIDs: [String], token: String) -> HTTPRequest {
        get("chat/color", items: userIDs.map { ("user_id", $0) }, token: token)
    }

    public func channelBadges(broadcasterID: String, token: String) -> HTTPRequest {
        get("chat/badges", items: [("broadcaster_id", broadcasterID)], token: token)
    }

    public func chatSettings(broadcasterID: String, moderatorID: String? = nil, token: String) -> HTTPRequest {
        get(
            "chat/settings",
            items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID)
            ],
            token: token
        )
    }

    public func sendChatMessage(broadcasterID: String, senderID: String, message: String, replyParentMessageID: String? = nil, token: String) -> HTTPRequest {
        var payload: [String: String] = [
            "broadcaster_id": broadcasterID,
            "sender_id": senderID,
            "message": message
        ]
        if let replyParentMessageID { payload["reply_parent_message_id"] = replyParentMessageID }
        return post("chat/messages", items: [], body: payload, token: token)
    }

    public func videoByID(_ id: String, token: String) -> HTTPRequest {
        get("videos", items: [("id", id)], token: token)
    }

    public func clipByID(_ id: String, token: String) -> HTTPRequest {
        get("clips", items: [("id", id)], token: token)
    }

    public func sendWhisper(fromUserID: String, toUserID: String, message: String, token: String) -> HTTPRequest {
        post("whispers", items: [("from_user_id", fromUserID), ("to_user_id", toUserID)], body: ["message": message], token: token)
    }

    public func banUser(broadcasterID: String, moderatorID: String, userID: String, duration: Int? = nil, reason: String? = nil, token: String) -> HTTPRequest {
        var inner: [AnyJSON] = [.init("user_id", userID)]
        if let duration { inner.append(.init("duration", duration)) }
        if let reason { inner.append(.init("reason", reason)) }
        let body = JSONObject([.init("data", JSONObject(inner))])
        return post(
            "moderation/bans",
            items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID)
            ],
            jsonBody: body,
            token: token
        )
    }

    public func unbanUser(broadcasterID: String, moderatorID: String, userID: String, token: String) -> HTTPRequest {
        delete(
            "moderation/bans",
            items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID),
                ("user_id", userID)
            ],
            token: token
        )
    }

    public func deleteMessage(broadcasterID: String, moderatorID: String, messageID: String? = nil, token: String) -> HTTPRequest {
        delete(
            "chat/messages",
            items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID),
                ("message_id", messageID)
            ],
            token: token
        )
    }

    public func resolveHeldMessage(moderatorID: String, messageID: String, allow: Bool, token: String) -> HTTPRequest {
        post(
            "moderation/automod/message",
            items: [],
            body: ["user_id": moderatorID, "msg_id": messageID, "action": allow ? "ALLOW" : "DENY"],
            token: token
        )
    }

    public func resolveUnbanRequest(broadcasterID: String, moderatorID: String, requestID: String, approve: Bool, note: String?, token: String) -> HTTPRequest {
        HTTPRequest(
            method: .patch,
            url: makeURL("moderation/unban_requests", items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID),
                ("unban_request_id", requestID),
                ("status", approve ? "approved" : "denied"),
                ("resolution_text", note.flatMap { $0.isEmpty ? nil : $0 }),
            ]),
            headers: headers(token: token)
        )
    }

    public func moderatedChannels(userID: String, after: String?, token: String) -> HTTPRequest {
        get("moderation/channels", items: [("user_id", userID), ("first", "100"), ("after", after)], token: token)
    }

    /// The people connected to the channel's chat right now. Twitch updates the list with a delay, so treat it as a
    /// snapshot rather than a join/leave stream.
    public func chatters(broadcasterID: String, moderatorID: String, first: Int = 100, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "chat/chatters",
            items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID),
                ("first", String(min(max(first, 1), 1000))),
                ("after", after),
            ],
            token: token
        )
    }

    /// The emotes the signed-in user can use anywhere. Naming a broadcaster adds that channel's follower emotes to the
    /// first page when the user follows it.
    public func userEmotes(userID: String, broadcasterID: String? = nil, after: String? = nil, token: String) -> HTTPRequest {
        get(
            "chat/emotes/user",
            items: [
                ("user_id", userID),
                ("broadcaster_id", broadcasterID),
                ("after", after),
            ],
            token: token
        )
    }

    public func pinnedMessage(broadcasterID: String, moderatorID: String, token: String) -> HTTPRequest {
        get("chat/pins", items: [("broadcaster_id", broadcasterID), ("moderator_id", moderatorID)], token: token)
    }

    public func updatePinnedMessage(broadcasterID: String, moderatorID: String, messageID: String, durationSeconds: Int? = nil, token: String) -> HTTPRequest {
        HTTPRequest(
            method: .patch,
            url: makeURL("chat/pins", items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID),
                ("message_id", messageID),
                ("duration_seconds", durationSeconds.map { String(min(max($0, 30), 1800)) }),
            ]),
            headers: headers(token: token)
        )
    }

    public func unpinMessage(broadcasterID: String, moderatorID: String, messageID: String, token: String) -> HTTPRequest {
        delete(
            "chat/pins",
            items: [
                ("broadcaster_id", broadcasterID),
                ("moderator_id", moderatorID),
                ("message_id", messageID),
            ],
            token: token
        )
    }

    /// The channel's banned and timed-out users. Passing user IDs filters the answer and makes Twitch ignore paging,
    /// so the page parameters are left out then.
    public func bannedUsers(broadcasterID: String, userIDs: [String] = [], first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get("moderation/banned", items: listItems(broadcasterID: broadcasterID, userIDs: userIDs, first: first, after: after), token: token)
    }

    public func moderators(broadcasterID: String, userIDs: [String] = [], first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get("moderation/moderators", items: listItems(broadcasterID: broadcasterID, userIDs: userIDs, first: first, after: after), token: token)
    }

    public func vips(broadcasterID: String, userIDs: [String] = [], first: Int = 20, after: String? = nil, token: String) -> HTTPRequest {
        get("channels/vips", items: listItems(broadcasterID: broadcasterID, userIDs: userIDs, first: first, after: after), token: token)
    }

    /// Changes only the properties set on `update`; Twitch rejects a request where none are.
    public func modifyChannel(broadcasterID: String, update: ChannelUpdate, token: String) -> HTTPRequest {
        var requestHeaders = headers(token: token)
        requestHeaders["Content-Type"] = "application/json"
        return HTTPRequest(
            method: .patch,
            url: makeURL("channels", items: [("broadcaster_id", broadcasterID)]),
            headers: requestHeaders,
            body: try? TwitchJSON.encoder.encode(update)
        )
    }

    func get(_ path: String, items: [(String, String?)], token: String?) -> HTTPRequest {
        HTTPRequest(method: .get, url: makeURL(path, items: items), headers: headers(token: token))
    }

    private func listItems(broadcasterID: String, userIDs: [String], first: Int, after: String?) -> [(String, String?)] {
        var items: [(String, String?)] = [("broadcaster_id", broadcasterID)]
        let filters = userIDs.prefix(100)
        guard filters.isEmpty else {
            for userID in filters {
                items.append(("user_id", userID))
            }
            return items
        }
        items.append(("first", String(min(max(first, 1), 100))))
        items.append(("after", after))
        return items
    }

    func post(_ path: String, items: [(String, String?)], body: [String: String], token: String?) -> HTTPRequest {
        var requestHeaders = headers(token: token)
        requestHeaders["Content-Type"] = "application/json"
        let data = try? TwitchJSON.encoder.encode(body)
        return HTTPRequest(method: .post, url: makeURL(path, items: items), headers: requestHeaders, body: data)
    }

    func post(_ path: String, items: [(String, String?)], jsonBody: JSONObject, token: String?) -> HTTPRequest {
        var requestHeaders = headers(token: token)
        requestHeaders["Content-Type"] = "application/json"
        return HTTPRequest(method: .post, url: makeURL(path, items: items), headers: requestHeaders, body: jsonBody.encoded())
    }

    func delete(_ path: String, items: [(String, String?)], token: String?) -> HTTPRequest {
        HTTPRequest(method: .delete, url: makeURL(path, items: items), headers: headers(token: token))
    }

    func makeURL(_ path: String, items: [(String, String?)]) -> URL {
        let base = baseURL.appendingPathComponent(path)
        return QueryEncoder.url(base.absoluteString, items: items) ?? base
    }

    func headers(token: String?) -> [String: String] {
        var result = ["Client-Id": clientID]
        if let token { result["Authorization"] = "Bearer \(token)" }
        return result
    }
}

struct AnyJSON: Sendable {
    let key: String
    let value: JSONValue

    init(_ key: String, _ value: String) {
        self.key = key
        self.value = .string(value)
    }

    init(_ key: String, _ value: Int) {
        self.key = key
        self.value = .int(value)
    }

    init(_ key: String, _ value: JSONObject) {
        self.key = key
        self.value = .object(value)
    }
}

enum JSONValue: Sendable {
    case string(String)
    case int(Int)
    case object(JSONObject)

    func serialized() -> Any {
        switch self {
        case .string(let value): return value
        case .int(let value): return value
        case .object(let object): return object.dictionary()
        }
    }
}

struct JSONObject: Sendable {
    let entries: [AnyJSON]

    init(_ entries: [AnyJSON]) {
        self.entries = entries
    }

    func dictionary() -> [String: Any] {
        var result: [String: Any] = [:]
        for entry in entries { result[entry.key] = entry.value.serialized() }
        return result
    }

    func encoded() -> Data? {
        try? JSONSerialization.data(withJSONObject: dictionary(), options: [.sortedKeys])
    }
}
