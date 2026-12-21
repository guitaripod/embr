import Foundation

public protocol TwitchAPIProviding: Sendable {
    func topStreams(after: String?, first: Int) async throws -> Page<LiveStream>
    func streams(gameID: String, after: String?, first: Int) async throws -> Page<LiveStream>
    func followedStreams(userID: String, after: String?, first: Int) async throws -> Page<LiveStream>
    func streams(userIDs: [String]) async throws -> [LiveStream]
    func topCategories(after: String?, first: Int) async throws -> Page<GameCategory>
    func searchCategories(query: String, after: String?, first: Int) async throws -> Page<GameCategory>
    func searchChannels(query: String, liveOnly: Bool, after: String?, first: Int) async throws -> Page<ChannelInfo>
    /// Live streams across up to 100 categories in one request, biggest first. A requirement with a default, so
    /// sources without it answer with nothing and a caller holding `any TwitchAPIProviding` reaches the client's own.
    func streams(gameIDs: [String], first: Int) async throws -> [LiveStream]
    /// Categories by id, with their box art.
    func categories(ids: [String]) async throws -> [GameCategory]
    func user(login: String) async throws -> TwitchUser?
    func users(ids: [String]) async throws -> [TwitchUser]
    func channelInfo(broadcasterID: String) async throws -> ChannelInfo?
    func videos(userID: String, after: String?, first: Int) async throws -> Page<VideoOnDemand>
    func clips(broadcasterID: String, after: String?, first: Int) async throws -> Page<Clip>
    /// A channel's clips created between `since` and `until`. Twitch reads a missing end as one week after the
    /// start, so a caller reaching further back than a week must name both. A requirement rather than only an
    /// extension method, so a caller holding `any TwitchAPIProviding` reaches the client's own windowed request.
    func clips(broadcasterID: String, after: String?, first: Int, since: Date?, until: Date?) async throws -> Page<Clip>
    func followedChannels(userID: String, after: String?, first: Int) async throws -> Page<FollowedChannel>
    /// Clips by id, up to a hundred at a time; a clip Twitch no longer has is left out.
    func clips(ids: [String]) async throws -> [Clip]
    /// Past broadcasts by id, up to a hundred at a time; a video Twitch no longer has is left out.
    func videos(ids: [String]) async throws -> [VideoOnDemand]
    func globalEmotes() async throws -> [Emote]
    func channelEmotes(broadcasterID: String) async throws -> [Emote]
    func globalBadges() async throws -> [Badge]
    func channelBadges(broadcasterID: String) async throws -> [Badge]
    func roomState(broadcasterID: String, moderatorID: String?) async throws -> RoomState
    func sendMessage(broadcasterID: String, senderID: String, text: String, replyParentMessageID: String?) async throws -> SendResult
    func banUser(broadcasterID: String, moderatorID: String, userID: String, duration: Int?, reason: String?) async throws
    func unbanUser(broadcasterID: String, moderatorID: String, userID: String) async throws
    func deleteMessage(broadcasterID: String, moderatorID: String, messageID: String?) async throws
    /// Lets a message AutoMod held into chat, or keeps it out.
    func resolveHeldMessage(moderatorID: String, messageID: String, allow: Bool) async throws
    func resolveUnbanRequest(broadcasterID: String, moderatorID: String, requestID: String, approve: Bool, note: String?) async throws
    /// The ids of the channels the user moderates.
    func moderatedChannelIDs(userID: String) async throws -> Set<String>
    /// The name color the user picked for chat, nil when they never picked one.
    func chatColor(userID: String) async throws -> ChatColor?
}

public extension TwitchAPIProviding {
    func chatColor(userID: String) async throws -> ChatColor? { nil }

    func streams(gameIDs: [String], first: Int) async throws -> [LiveStream] { [] }

    func categories(ids: [String]) async throws -> [GameCategory] { [] }

    func clips(ids: [String]) async throws -> [Clip] { [] }

    func videos(ids: [String]) async throws -> [VideoOnDemand] { [] }

    /// Sources that cannot filter by creation date answer with the unfiltered list rather than with
    /// nothing.
    func clips(broadcasterID: String, after: String?, first: Int, since: Date?, until: Date?) async throws -> Page<Clip> {
        try await clips(broadcasterID: broadcasterID, after: after, first: first)
    }
}

public protocol ChatSource: Sendable {
    func start() -> AsyncStream<ChatEvent>
    func stop() async
    func send(_ text: String, replyParentID: String?) async throws -> SendResult
    /// Nudge the source to reconnect if its connection is stale or has given up
    /// (e.g. on app foreground or network restore).
    func wake() async
}

public extension ChatSource {
    func wake() async {}
}

public protocol ThirdPartyEmoteSource: Sendable {
    var provider: EmoteProvider { get }
    func globalEmotes() async throws -> [Emote]
    func channelEmotes(twitchUserID: String) async throws -> [Emote]
}

public protocol EmoteEventStreaming: Sendable {
    func updates(emoteSetID: String) -> AsyncStream<EmoteSetUpdate>
}

public protocol EmoteCataloging: Sendable {
    func loadGlobal() async -> (emotes: EmoteCatalog, badges: BadgeCatalog)
    func loadChannel(broadcasterID: String, login: String) async -> (emotes: EmoteCatalog, badges: BadgeCatalog)
}

public protocol PlaybackResolving: Sendable {
    /// A live stream; with a pass for Hyper (a Founding Member's purchase proof or the day's taste) the resolution
    /// also carries the Hyper Low Latency link.
    func resolveLive(channelLogin: String, hyper: HyperPass?) async throws -> PlaybackResolution
    func resolveVOD(videoID: String) async throws -> PlaybackResolution
}

extension PlaybackResolving {
    public func resolveLive(channelLogin: String) async throws -> PlaybackResolution {
        try await resolveLive(channelLogin: channelLogin, hyper: nil)
    }
}

public protocol TokenStoring: Sendable {
    func load() async -> StoredCredentials?
    func save(_ credentials: StoredCredentials) async
    func clear() async
}

public protocol AuthControlling: Sendable {
    func currentUser() async -> AuthenticatedUser?
    func logout() async
    func validAccessToken() async throws -> String
    func appAccessToken() async throws -> String
    /// Twitch refused `token` with a 401; when it is the shared app token the session stops using it.
    func appTokenRejected(_ token: String) async
}

extension AuthControlling {
    public func appTokenRejected(_ token: String) async {}
}

public protocol RecentMessagesProviding: Sendable {
    func recentMessages(channelLogin: String, limit: Int) async -> [ChatMessage]
}
