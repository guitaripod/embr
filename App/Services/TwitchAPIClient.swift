import Foundation
import EmbrCore
import MidgarCore

final class TwitchAPIClient: TwitchAPIProviding {
    static let shared = TwitchAPIClient()

    private let transport: HTTPTransport
    private let auth: AuthControlling
    private let factory: HelixRequestFactory
    private let clientID: String
    private let shelf: ResponseShelf

    init(
        transport: HTTPTransport = URLSessionTransport.shared,
        auth: AuthControlling = AuthService.shared,
        clientID: String = Configuration.current.twitchClientID,
        shelf: ResponseShelf = .shared
    ) {
        self.transport = transport
        self.shelf = shelf
        self.auth = auth
        self.factory = HelixRequestFactory(clientID: clientID)
        self.clientID = clientID
    }

    func topStreams(after: String?, first: Int) async throws -> Page<LiveStream> {
        let token = try await browseToken()
        let response = try await perform(factory.topStreams(first: first, after: after, token: token))
        return try page(response, decoding: StreamDTO.self, map: Self.liveStream)
    }

    func streams(gameID: String, after: String?, first: Int) async throws -> Page<LiveStream> {
        let token = try await browseToken()
        let response = try await perform(factory.streamsByGame(gameID: gameID, first: first, after: after, token: token))
        return try page(response, decoding: StreamDTO.self, map: Self.liveStream)
    }

    func followedStreams(userID: String, after: String?, first: Int) async throws -> Page<LiveStream> {
        let token = try await userToken()
        let response = try await perform(factory.followedStreams(userID: userID, first: first, after: after, token: token))
        return try page(response, decoding: StreamDTO.self, map: Self.liveStream)
    }

    func streams(userIDs: [String]) async throws -> [LiveStream] {
        guard !userIDs.isEmpty else { return [] }
        let token = try await browseToken()
        let response = try await perform(factory.streamsByUserIDs(userIDs, token: token))
        return try list(response, decoding: StreamDTO.self, map: Self.liveStream)
    }

    func streams(gameIDs: [String], first: Int) async throws -> [LiveStream] {
        guard !gameIDs.isEmpty else { return [] }
        let token = try await browseToken()
        let response = try await perform(factory.streamsByGames(gameIDs, first: first, token: token))
        return try list(response, decoding: StreamDTO.self, map: Self.liveStream)
    }

    func categories(ids: [String]) async throws -> [GameCategory] {
        guard !ids.isEmpty else { return [] }
        let token = try await browseToken()
        let response = try await perform(factory.gamesByIDs(ids, token: token))
        return try list(response, decoding: GameDTO.self, map: Self.gameCategory)
    }

    /// The IGDB ids Twitch keeps for its categories, which name the same games on IGDB.
    func igdbIDs(gameIDs: [String]) async throws -> [String: Int] {
        guard !gameIDs.isEmpty else { return [:] }
        return try await shelved(keep: .month, token: browseToken, request: { self.factory.gamesByIDs(gameIDs, token: $0) }, send: perform) { response in
            try self.decodeList(response, as: GameDTO.self).reduce(into: [:]) { result, game in
                if let id = game.igdbID.flatMap(Int.init) { result[game.id] = id }
            }
        }
    }

    /// Asks IGDB, which Twitch runs and opens to any Twitch app with its app token, for games coming out.
    func igdbReleases(query: String, channelsByIGDB: [Int: Int]) async throws -> [ActivityRadar.Release] {
        guard let url = URL(string: "https://api.igdb.com/v4/games") else { return [] }
        let token = try await auth.appAccessToken()
        let response = try await sendIGDB(igdbRequest(url: url, query: query, token: token))
        return try ActivityRadar.releases(from: response.body, channelsByIGDB: channelsByIGDB)
    }

    /// One IGDB `multiquery` for a game page, answered as IGDB sends it.
    func igdbGame(igdbID: Int) async throws -> IGDBGameDetail? {
        let query = IGDBGameQuery.body(igdbID: igdbID)
        return try await shelved(keep: .week, token: auth.appAccessToken, request: { self.igdbRequest(url: IGDBGameQuery.endpoint, query: query, token: $0) }, send: sendIGDB) {
            try IGDBGameQuery.decode($0.body)
        }
    }

    private func igdbRequest(url: URL, query: String, token: String) -> HTTPRequest {
        HTTPRequest(
            method: .post,
            url: url,
            headers: ["Client-ID": clientID, "Authorization": "Bearer \(token)", "Accept": "application/json", "Content-Type": "text/plain"],
            body: Data(query.utf8)
        )
    }

    private func sendIGDB(_ request: HTTPRequest) async throws -> HTTPResponse {
        let response = try await transport.send(request)
        guard response.isSuccess else {
            await reportRejected(request, response)
            MidgarLog.notice("IGDB \(request.url.lastPathComponent): \(response.status)", category: .api)
            throw APIError.from(status: response.status, rateLimitReset: nil)
        }
        return response
    }

    /// Answers a request whose answer changes slowly from ``ResponseShelf`` when it holds one younger than `keep`, so
    /// no token is fetched and no quota is spent; otherwise sends it and shelves the answer once it reads. The shelf is
    /// keyed by the request without its credentials.
    private func shelved<T>(
        keep: TimeInterval,
        token: () async throws -> String,
        request make: (String) -> HTTPRequest,
        send: (HTTPRequest) async throws -> HTTPResponse,
        decode: (HTTPResponse) throws -> T
    ) async throws -> T {
        let key = make("")
        if let body = await shelf.body(for: key, maxAge: keep), let value = try? decode(HTTPResponse(status: 200, headers: [:], body: body)) {
            return value
        }
        let response = try await send(make(try await token()))
        let value = try decode(response)
        await shelf.keep(response.body, for: key)
        return value
    }

    /// Twitch's category for an IGDB game, when Twitch has one.
    func category(igdbID: Int) async throws -> GameCategory? {
        try await shelved(keep: .month, token: browseToken, request: { self.factory.gamesByIGDBID(igdbID, token: $0) }, send: perform) {
            try self.list($0, decoding: GameDTO.self, map: Self.gameCategory).first
        }
    }

    /// Twitch's own status page: which of its services are down or slow, and the incidents it is working on.
    func twitchStatus() async throws -> ActivityRadar.TwitchStatus {
        guard let url = URL(string: "https://status.twitch.com/api/v2/summary.json") else { throw APIError.notFound }
        let response = try await transport.send(HTTPRequest(method: .get, url: url, headers: ["Accept": "application/json"]))
        guard response.isSuccess else { throw APIError.from(status: response.status, rateLimitReset: nil) }
        return try ActivityRadar.TwitchStatus.decode(response.body)
    }

    func video(id: String) async throws -> VideoOnDemand? {
        let token = try await browseToken()
        let response = try await perform(factory.videoByID(id, token: token))
        return try list(response, decoding: VideoDTO.self, map: Self.video).first
    }

    func clip(id: String) async throws -> Clip? {
        let token = try await browseToken()
        let response = try await perform(factory.clipByID(id, token: token))
        return try list(response, decoding: ClipDTO.self, map: Self.clip).first
    }

    func sendWhisper(fromUserID: String, toUserID: String, text: String) async throws {
        let token = try await userToken()
        try expectNoContent(try await transport.send(factory.sendWhisper(fromUserID: fromUserID, toUserID: toUserID, message: text, token: token)))
    }

    func topCategories(after: String?, first: Int) async throws -> Page<GameCategory> {
        let token = try await browseToken()
        let response = try await perform(factory.topGames(first: first, after: after, token: token))
        return try page(response, decoding: GameDTO.self, map: Self.gameCategory)
    }

    func searchCategories(query: String, after: String?, first: Int) async throws -> Page<GameCategory> {
        let token = try await browseToken()
        let response = try await perform(factory.searchCategories(query: query, first: first, after: after, token: token))
        return try page(response, decoding: GameDTO.self, map: Self.gameCategory)
    }

    func searchChannels(query: String, liveOnly: Bool, after: String?, first: Int) async throws -> Page<ChannelInfo> {
        let token = try await browseToken()
        let response = try await perform(factory.searchChannels(query: query, liveOnly: liveOnly, first: first, after: after, token: token))
        return try page(response, decoding: ChannelSearchDTO.self, map: Self.channelInfo)
    }

    func user(login: String) async throws -> TwitchUser? {
        let token = try await browseToken()
        let response = try await perform(factory.usersByLogins([login], token: token))
        return try list(response, decoding: UserDTO.self, map: Self.user).first
    }

    func users(ids: [String]) async throws -> [TwitchUser] {
        guard !ids.isEmpty else { return [] }
        let token = try await browseToken()
        let response = try await perform(factory.usersByIDs(ids, token: token))
        return try list(response, decoding: UserDTO.self, map: Self.user)
    }

    func channelInfo(broadcasterID: String) async throws -> ChannelInfo? {
        let token = try await browseToken()
        let response = try await perform(factory.channelInformation(broadcasterID: broadcasterID, token: token))
        return try list(response, decoding: ChannelDTO.self, map: Self.channelInfo).first
    }

    func videos(userID: String, after: String?, first: Int) async throws -> Page<VideoOnDemand> {
        let token = try await browseToken()
        let response = try await perform(factory.videos(userID: userID, first: first, after: after, token: token))
        return try page(response, decoding: VideoDTO.self, map: Self.video)
    }

    func clips(broadcasterID: String, after: String?, first: Int) async throws -> Page<Clip> {
        try await clips(broadcasterID: broadcasterID, after: after, first: first, since: nil, until: nil)
    }

    func clips(broadcasterID: String, after: String?, first: Int, since: Date?, until: Date?) async throws -> Page<Clip> {
        let token = try await browseToken()
        let response = try await perform(factory.clips(
            broadcasterID: broadcasterID, first: first, after: after, startedAt: since, endedAt: until, token: token))
        return try page(response, decoding: ClipDTO.self, map: Self.clip)
    }

    func clips(ids: [String]) async throws -> [Clip] {
        guard !ids.isEmpty else { return [] }
        let token = try await browseToken()
        let response = try await perform(factory.clipsByIDs(ids, token: token))
        return try list(response, decoding: ClipDTO.self, map: Self.clip)
    }

    func videos(ids: [String]) async throws -> [VideoOnDemand] {
        guard !ids.isEmpty else { return [] }
        let token = try await browseToken()
        let response = try await perform(factory.videosByIDs(ids, token: token))
        return try list(response, decoding: VideoDTO.self, map: Self.video)
    }

    func followedChannels(userID: String, after: String?, first: Int) async throws -> Page<FollowedChannel> {
        let token = try await userToken()
        let response = try await perform(factory.followedChannels(userID: userID, first: first, after: after, token: token))
        return try page(response, decoding: FollowedChannelDTO.self, map: Self.followedChannel)
    }

    func schedule(broadcasterID: String) async throws -> [ScheduleSegment] {
        let token = try await browseToken()
        let response = try await perform(factory.schedule(broadcasterID: broadcasterID, token: token))
        let decoded = try TwitchJSON.decode(ScheduleEnvelopeDTO.self, from: response.body)
        return (decoded.data.segments ?? []).map(Self.scheduleSegment)
    }

    func globalEmotes() async throws -> [Emote] {
        let token = try await browseToken()
        let response = try await perform(factory.globalEmotes(token: token))
        return try list(response, decoding: EmoteDTO.self, map: Self.emote)
    }

    func channelEmotes(broadcasterID: String) async throws -> [Emote] {
        let token = try await browseToken()
        let response = try await perform(factory.channelEmotes(broadcasterID: broadcasterID, token: token))
        return try list(response, decoding: EmoteDTO.self, map: Self.emote)
    }

    func globalBadges() async throws -> [Badge] {
        let token = try await browseToken()
        let response = try await perform(factory.globalBadges(token: token))
        return Self.badges(try decodeList(response, as: BadgeSetDTO.self))
    }

    func channelBadges(broadcasterID: String) async throws -> [Badge] {
        let token = try await browseToken()
        let response = try await perform(factory.channelBadges(broadcasterID: broadcasterID, token: token))
        return Self.badges(try decodeList(response, as: BadgeSetDTO.self))
    }

    func chatColor(userID: String) async throws -> ChatColor? {
        let token = try await browseToken()
        let response = try await perform(factory.chatColors(userIDs: [userID], token: token))
        return try decodeList(response, as: ChatColorDTO.self).first.flatMap { ChatColor(hex: $0.color) }
    }

    func roomState(broadcasterID: String, moderatorID: String?) async throws -> RoomState {
        let token = try await browseToken()
        let response = try await perform(factory.chatSettings(broadcasterID: broadcasterID, moderatorID: moderatorID, token: token))
        guard let dto = try decodeList(response, as: ChatSettingsDTO.self).first else {
            throw APIError.decoding("Missing chat settings")
        }
        return Self.roomState(dto)
    }

    func sendMessage(broadcasterID: String, senderID: String, text: String, replyParentMessageID: String?) async throws -> SendResult {
        let token = try await userToken()
        let response = try await perform(
            factory.sendChatMessage(
                broadcasterID: broadcasterID,
                senderID: senderID,
                message: text,
                replyParentMessageID: replyParentMessageID,
                token: token
            )
        )
        guard let dto = try decodeList(response, as: SendMessageResultDTO.self).first else {
            throw APIError.decoding("Missing send result")
        }
        return Self.sendResult(dto)
    }

    func banUser(broadcasterID: String, moderatorID: String, userID: String, duration: Int?, reason: String?) async throws {
        let token = try await userToken()
        let response = try await transport.send(
            factory.banUser(
                broadcasterID: broadcasterID,
                moderatorID: moderatorID,
                userID: userID,
                duration: duration,
                reason: reason,
                token: token
            )
        )
        try expectNoContent(response)
    }

    func unbanUser(broadcasterID: String, moderatorID: String, userID: String) async throws {
        let token = try await userToken()
        let response = try await transport.send(
            factory.unbanUser(broadcasterID: broadcasterID, moderatorID: moderatorID, userID: userID, token: token)
        )
        try expectNoContent(response)
    }

    func deleteMessage(broadcasterID: String, moderatorID: String, messageID: String?) async throws {
        let token = try await userToken()
        let response = try await transport.send(
            factory.deleteMessage(broadcasterID: broadcasterID, moderatorID: moderatorID, messageID: messageID, token: token)
        )
        try expectNoContent(response)
    }

    func resolveHeldMessage(moderatorID: String, messageID: String, allow: Bool) async throws {
        let token = try await userToken()
        let response = try await transport.send(factory.resolveHeldMessage(moderatorID: moderatorID, messageID: messageID, allow: allow, token: token))
        try expectNoContent(response)
    }

    func resolveUnbanRequest(broadcasterID: String, moderatorID: String, requestID: String, approve: Bool, note: String?) async throws {
        let token = try await userToken()
        let response = try await transport.send(factory.resolveUnbanRequest(
            broadcasterID: broadcasterID, moderatorID: moderatorID, requestID: requestID, approve: approve, note: note, token: token
        ))
        try expectNoContent(response)
    }

    func moderatedChannelIDs(userID: String) async throws -> Set<String> {
        let token = try await userToken()
        var ids = Set<String>()
        var cursor: String?
        for _ in 0..<10 {
            let response = try await transport.send(factory.moderatedChannels(userID: userID, after: cursor, token: token))
            guard response.isSuccess else { throw mappedError(response) }
            let decoded = try TwitchJSON.decode(HelixResponse<ModeratedChannelDTO>.self, from: response.body)
            ids.formUnion(decoded.data.map(\.broadcasterID))
            cursor = decoded.pagination?.cursor
            if cursor == nil || cursor?.isEmpty == true { break }
        }
        return ids
    }

    /// One page of everyone connected to a channel's chat, lurkers included, with Twitch's count of all of them, which
    /// Twitch tells only the broadcaster and their moderators (`moderator:read:chatters`).
    func chatters(broadcasterID: String, moderatorID: String, after: String?, first: Int = 1000) async throws -> (page: Page<ChannelUser>, total: Int) {
        let token = try await userToken()
        let response = try await transport.send(factory.chatters(
            broadcasterID: broadcasterID, moderatorID: moderatorID, first: first, after: after, token: token
        ))
        guard response.isSuccess else { throw mappedError(response) }
        let decoded = try TwitchJSON.decode(HelixResponse<ChannelUser>.self, from: response.body)
        let cursor = decoded.pagination?.cursor.flatMap { $0.isEmpty ? nil : $0 }
        return (Page(items: decoded.data, cursor: cursor), decoded.total ?? decoded.data.count)
    }

    private func userToken() async throws -> String {
        try await auth.validAccessToken()
    }

    private func browseToken() async throws -> String {
        if let token = try? await auth.validAccessToken() {
            return token
        }
        return try await auth.appAccessToken()
    }

    private func perform(_ request: HTTPRequest) async throws -> HTTPResponse {
        let response = try await transport.send(request)
        guard response.isSuccess else {
            await reportRejected(request, response)
            throw mappedError(response)
        }
        return response
    }

    /// Tells the session a 401 came back for the app token it shares, so a token Twitch no longer takes is not kept.
    private func reportRejected(_ request: HTTPRequest, _ response: HTTPResponse) async {
        guard response.status == 401, let header = request.headers["Authorization"], header.hasPrefix("Bearer ") else { return }
        await auth.appTokenRejected(String(header.dropFirst("Bearer ".count)))
    }

    private func expectNoContent(_ response: HTTPResponse) throws {
        guard response.isSuccess else { throw mappedError(response) }
    }

    private func mappedError(_ response: HTTPResponse) -> APIError {
        let error = APIError.from(status: response.status, rateLimitReset: response.rateLimit?.resetAt)
        MidgarLog.error("Helix \(response.status): \(error)", category: .api)
        return error
    }

    private func decodeList<DTO: Decodable & Sendable>(_ response: HTTPResponse, as type: DTO.Type) throws -> [DTO] {
        try TwitchJSON.decode(HelixResponse<DTO>.self, from: response.body).data
    }

    private func page<DTO: Decodable & Sendable, Element>(
        _ response: HTTPResponse,
        decoding type: DTO.Type,
        map: (DTO) -> Element
    ) throws -> Page<Element> where Element: Sendable & Equatable {
        let decoded = try TwitchJSON.decode(HelixResponse<DTO>.self, from: response.body)
        return Page(items: decoded.data.map(map), cursor: decoded.pagination?.cursor)
    }

    private func list<DTO: Decodable & Sendable, Element>(
        _ response: HTTPResponse,
        decoding type: DTO.Type,
        map: (DTO) -> Element
    ) throws -> [Element] {
        try decodeList(response, as: type).map(map)
    }
}

private extension TwitchAPIClient {
    static func liveStream(_ dto: StreamDTO) -> LiveStream {
        LiveStream(
            id: dto.id,
            userID: dto.userID,
            userLogin: dto.userLogin,
            userName: dto.userName,
            gameID: dto.gameID,
            gameName: dto.gameName,
            title: dto.title,
            viewerCount: dto.viewerCount,
            startedAt: dto.startedAt,
            language: dto.language,
            thumbnailURLTemplate: dto.thumbnailURL,
            tags: dto.tags ?? [],
            isMature: dto.isMature ?? false
        )
    }

    static func gameCategory(_ dto: GameDTO) -> GameCategory {
        GameCategory(id: dto.id, name: dto.name, boxArtURLTemplate: dto.boxArtURL)
    }

    static func channelInfo(_ dto: ChannelSearchDTO) -> ChannelInfo {
        ChannelInfo(
            id: dto.id,
            broadcasterLogin: dto.broadcasterLogin,
            broadcasterName: dto.displayName,
            gameID: dto.gameID,
            gameName: dto.gameName,
            title: dto.title,
            language: "",
            tags: dto.tags ?? [],
            isLive: dto.isLive,
            thumbnailURL: dto.thumbnailURL.isEmpty ? nil : dto.thumbnailURL
        )
    }

    static func channelInfo(_ dto: ChannelDTO) -> ChannelInfo {
        ChannelInfo(
            id: dto.broadcasterID,
            broadcasterLogin: dto.broadcasterLogin,
            broadcasterName: dto.broadcasterName,
            gameID: dto.gameID,
            gameName: dto.gameName,
            title: dto.title,
            language: dto.broadcasterLanguage,
            tags: dto.tags ?? []
        )
    }

    static func user(_ dto: UserDTO) -> TwitchUser {
        TwitchUser(
            id: dto.id,
            login: dto.login,
            displayName: dto.displayName,
            profileImageURL: dto.profileImageURL.flatMap(URL.init(string:)),
            description: dto.description ?? "",
            broadcasterType: dto.broadcasterType ?? "",
            createdAt: dto.createdAt
        )
    }

    static func video(_ dto: VideoDTO) -> VideoOnDemand {
        VideoOnDemand(
            id: dto.id,
            userID: dto.userID,
            userLogin: dto.userLogin,
            userName: dto.userName,
            title: dto.title,
            createdAt: dto.createdAt,
            publishedAt: dto.publishedAt,
            thumbnailURLTemplate: dto.thumbnailURL,
            viewCount: dto.viewCount,
            durationSeconds: HelixDuration.seconds(from: dto.duration),
            type: dto.type,
            language: dto.language
        )
    }

    static func clip(_ dto: ClipDTO) -> Clip {
        Clip(
            id: dto.id,
            broadcasterID: dto.broadcasterID,
            broadcasterName: dto.broadcasterName,
            creatorName: dto.creatorName,
            title: dto.title,
            gameID: dto.gameID,
            viewCount: dto.viewCount,
            createdAt: dto.createdAt,
            thumbnailURL: dto.thumbnailURL.flatMap(URL.init(string:)),
            duration: dto.duration,
            url: dto.url.flatMap(URL.init(string:))
        )
    }

    static func followedChannel(_ dto: FollowedChannelDTO) -> FollowedChannel {
        FollowedChannel(
            id: dto.broadcasterID,
            broadcasterLogin: dto.broadcasterLogin,
            broadcasterName: dto.broadcasterName,
            followedAt: dto.followedAt
        )
    }

    static func scheduleSegment(_ dto: ScheduleSegmentDTO) -> ScheduleSegment {
        ScheduleSegment(
            id: dto.id,
            startTime: dto.startTime,
            endTime: dto.endTime,
            title: dto.title,
            categoryName: dto.category?.name,
            isRecurring: dto.isRecurring ?? false,
            canceledUntil: dto.canceledUntil
        )
    }

    static func emote(_ dto: EmoteDTO) -> Emote {
        var urls: [EmoteScale: URL] = [:]
        if let raw = dto.images.url1x, let url = URL(string: raw) { urls[.x1] = url }
        if let raw = dto.images.url2x, let url = URL(string: raw) { urls[.x2] = url }
        if let raw = dto.images.url4x, let url = URL(string: raw) { urls[.x4] = url }
        let isAnimated = dto.format?.contains("animated") ?? false
        return Emote(
            id: dto.id,
            name: dto.name,
            provider: .twitch,
            images: EmoteImageSet(urlsByScale: urls),
            isAnimated: isAnimated,
            isZeroWidth: false,
            ownerID: dto.ownerID
        )
    }

    static func badges(_ dtos: [BadgeSetDTO]) -> [Badge] {
        var result: [Badge] = []
        for set in dtos {
            for version in set.versions {
                var urls: [EmoteScale: URL] = [:]
                if let raw = version.imageURL1x, let url = URL(string: raw) { urls[.x1] = url }
                if let raw = version.imageURL2x, let url = URL(string: raw) { urls[.x2] = url }
                if let raw = version.imageURL4x, let url = URL(string: raw) { urls[.x4] = url }
                result.append(
                    Badge(
                        id: version.id,
                        setID: set.setID,
                        version: version.id,
                        title: version.title ?? "",
                        provider: .twitch,
                        images: EmoteImageSet(urlsByScale: urls)
                    )
                )
            }
        }
        return result
    }

    static func roomState(_ dto: ChatSettingsDTO) -> RoomState {
        RoomState(
            emoteOnly: dto.emoteMode,
            followersOnly: dto.followerMode ? (dto.followerModeDuration ?? 0) : nil,
            subscribersOnly: dto.subscriberMode,
            slowMode: dto.slowMode ? (dto.slowModeWaitTime ?? 0) : nil,
            uniqueChat: dto.uniqueChatMode
        )
    }
}

private struct StreamDTO: Decodable, Sendable {
    let id: String
    let userID: String
    let userLogin: String
    let userName: String
    let gameID: String
    let gameName: String
    let title: String
    let viewerCount: Int
    let startedAt: Date
    let language: String
    let thumbnailURL: String
    let tags: [String]?
    let isMature: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case userLogin = "user_login"
        case userName = "user_name"
        case gameID = "game_id"
        case gameName = "game_name"
        case title
        case viewerCount = "viewer_count"
        case startedAt = "started_at"
        case language
        case thumbnailURL = "thumbnail_url"
        case tags
        case isMature = "is_mature"
    }
}

private struct GameDTO: Decodable, Sendable {
    let id: String
    let name: String
    let boxArtURL: String
    let igdbID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case boxArtURL = "box_art_url"
        case igdbID = "igdb_id"
    }
}

private struct ChannelSearchDTO: Decodable, Sendable {
    let id: String
    let broadcasterLogin: String
    let displayName: String
    let gameID: String
    let gameName: String
    let title: String
    let isLive: Bool
    let tags: [String]?
    let thumbnailURL: String

    enum CodingKeys: String, CodingKey {
        case id
        case broadcasterLogin = "broadcaster_login"
        case displayName = "display_name"
        case gameID = "game_id"
        case gameName = "game_name"
        case title
        case isLive = "is_live"
        case tags
        case thumbnailURL = "thumbnail_url"
    }
}

private struct UserDTO: Decodable, Sendable {
    let id: String
    let login: String
    let displayName: String
    let profileImageURL: String?
    let description: String?
    let broadcasterType: String?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case login
        case displayName = "display_name"
        case profileImageURL = "profile_image_url"
        case description
        case broadcasterType = "broadcaster_type"
        case createdAt = "created_at"
    }
}

private struct ChannelDTO: Decodable, Sendable {
    let broadcasterID: String
    let broadcasterLogin: String
    let broadcasterName: String
    let gameID: String
    let gameName: String
    let title: String
    let broadcasterLanguage: String
    let tags: [String]?

    enum CodingKeys: String, CodingKey {
        case broadcasterID = "broadcaster_id"
        case broadcasterLogin = "broadcaster_login"
        case broadcasterName = "broadcaster_name"
        case gameID = "game_id"
        case gameName = "game_name"
        case title
        case broadcasterLanguage = "broadcaster_language"
        case tags
    }
}

private struct VideoDTO: Decodable, Sendable {
    let id: String
    let userID: String
    let userLogin: String
    let userName: String
    let title: String
    let createdAt: Date
    let publishedAt: Date
    let thumbnailURL: String
    let viewCount: Int
    let duration: String
    let type: String
    let language: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case userLogin = "user_login"
        case userName = "user_name"
        case title
        case createdAt = "created_at"
        case publishedAt = "published_at"
        case thumbnailURL = "thumbnail_url"
        case viewCount = "view_count"
        case duration
        case type
        case language
    }
}

private struct ClipDTO: Decodable, Sendable {
    let id: String
    let broadcasterID: String
    let broadcasterName: String
    let creatorName: String
    let title: String
    let gameID: String
    let viewCount: Int
    let createdAt: Date
    let thumbnailURL: String?
    let duration: Double
    let url: String?

    enum CodingKeys: String, CodingKey {
        case id
        case broadcasterID = "broadcaster_id"
        case broadcasterName = "broadcaster_name"
        case creatorName = "creator_name"
        case title
        case gameID = "game_id"
        case viewCount = "view_count"
        case createdAt = "created_at"
        case thumbnailURL = "thumbnail_url"
        case duration
        case url
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        broadcasterID = try container.decode(String.self, forKey: .broadcasterID)
        broadcasterName = try container.decode(String.self, forKey: .broadcasterName)
        creatorName = try container.decode(String.self, forKey: .creatorName)
        title = try container.decode(String.self, forKey: .title)
        gameID = try container.decodeIfPresent(String.self, forKey: .gameID) ?? ""
        viewCount = try container.decode(Int.self, forKey: .viewCount)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        thumbnailURL = try container.decodeIfPresent(String.self, forKey: .thumbnailURL)
        duration = try container.decode(Double.self, forKey: .duration)
        url = try container.decodeIfPresent(String.self, forKey: .url)
    }
}

private struct FollowedChannelDTO: Decodable, Sendable {
    let broadcasterID: String
    let broadcasterLogin: String
    let broadcasterName: String
    let followedAt: Date

    enum CodingKeys: String, CodingKey {
        case broadcasterID = "broadcaster_id"
        case broadcasterLogin = "broadcaster_login"
        case broadcasterName = "broadcaster_name"
        case followedAt = "followed_at"
    }
}

private struct ScheduleEnvelopeDTO: Decodable, Sendable {
    let data: ScheduleDataDTO
}

private struct ScheduleDataDTO: Decodable, Sendable {
    let segments: [ScheduleSegmentDTO]?
}

private struct ScheduleSegmentDTO: Decodable, Sendable {
    let id: String
    let startTime: Date
    let endTime: Date?
    let title: String
    let canceledUntil: Date?
    let category: ScheduleCategoryDTO?
    let isRecurring: Bool?

    enum CodingKeys: String, CodingKey {
        case id
        case startTime = "start_time"
        case endTime = "end_time"
        case title
        case canceledUntil = "canceled_until"
        case category
        case isRecurring = "is_recurring"
    }
}

private struct ScheduleCategoryDTO: Decodable, Sendable {
    let id: String?
    let name: String?
}

private struct EmoteImagesDTO: Decodable, Sendable {
    let url1x: String?
    let url2x: String?
    let url4x: String?

    enum CodingKeys: String, CodingKey {
        case url1x = "url_1x"
        case url2x = "url_2x"
        case url4x = "url_4x"
    }
}

private struct EmoteDTO: Decodable, Sendable {
    let id: String
    let name: String
    let images: EmoteImagesDTO
    let format: [String]?
    let scale: [String]?
    let themeMode: [String]?
    let emoteType: String?
    let emoteSetID: String?
    let ownerID: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case images
        case format
        case scale
        case themeMode = "theme_mode"
        case emoteType = "emote_type"
        case emoteSetID = "emote_set_id"
        case ownerID = "owner_id"
    }
}

private struct BadgeVersionDTO: Decodable, Sendable {
    let id: String
    let imageURL1x: String?
    let imageURL2x: String?
    let imageURL4x: String?
    let title: String?
    let description: String?

    enum CodingKeys: String, CodingKey {
        case id
        case imageURL1x = "image_url_1x"
        case imageURL2x = "image_url_2x"
        case imageURL4x = "image_url_4x"
        case title
        case description
    }
}

private struct BadgeSetDTO: Decodable, Sendable {
    let setID: String
    let versions: [BadgeVersionDTO]

    enum CodingKeys: String, CodingKey {
        case setID = "set_id"
        case versions
    }
}

private struct ChatSettingsDTO: Decodable, Sendable {
    let emoteMode: Bool
    let followerMode: Bool
    let followerModeDuration: Int?
    let slowMode: Bool
    let slowModeWaitTime: Int?
    let subscriberMode: Bool
    let uniqueChatMode: Bool

    enum CodingKeys: String, CodingKey {
        case emoteMode = "emote_mode"
        case followerMode = "follower_mode"
        case followerModeDuration = "follower_mode_duration"
        case slowMode = "slow_mode"
        case slowModeWaitTime = "slow_mode_wait_time"
        case subscriberMode = "subscriber_mode"
        case uniqueChatMode = "unique_chat_mode"
    }
}

private struct DropReasonDTO: Decodable, Sendable {
    let code: String
    let message: String
}

private struct ChatColorDTO: Decodable, Sendable {
    let color: String
}

private struct SendMessageResultDTO: Decodable, Sendable {
    let messageID: String?
    let isSent: Bool
    let dropReason: DropReasonDTO?

    enum CodingKeys: String, CodingKey {
        case messageID = "message_id"
        case isSent = "is_sent"
        case dropReason = "drop_reason"
    }
}

private extension TwitchAPIClient {
    static func sendResult(_ dto: SendMessageResultDTO) -> SendResult {
        SendResult(
            messageID: dto.messageID,
            isSent: dto.isSent,
            dropReason: dto.dropReason.map { "\($0.code): \($0.message)" }
        )
    }
}
