import Foundation

/// A streamer's public channel as Twitch's own site reads it: banner, followers, socials, About panels, the last fifty
/// broadcasts, subscriber emotes and most watched clips.
public nonisolated struct StreamerProfile: Sendable, Equatable {
    public nonisolated struct Social: Sendable, Equatable, Hashable {
        public let name: String
        public let title: String
        public let url: URL

        public init(name: String, title: String, url: URL) {
            self.name = name
            self.title = title
            self.url = url
        }
    }

    public nonisolated struct Panel: Sendable, Equatable, Hashable {
        public let id: String
        public let title: String
        public let text: String
        public let imageURL: URL?
        public let linkURL: URL?

        public init(id: String, title: String, text: String, imageURL: URL?, linkURL: URL?) {
            self.id = id
            self.title = title
            self.text = text
            self.imageURL = imageURL
            self.linkURL = linkURL
        }
    }

    public nonisolated struct Broadcast: Sendable, Equatable, Hashable {
        public let startedAt: Date
        public let length: TimeInterval
        public let gameID: String
        public let gameName: String
        public let boxArtURL: URL?

        public init(startedAt: Date, length: TimeInterval, gameID: String, gameName: String, boxArtURL: URL? = nil) {
            self.startedAt = startedAt
            self.length = length
            self.gameID = gameID
            self.gameName = gameName
            self.boxArtURL = boxArtURL
        }
    }

    public nonisolated struct LiveNow: Sendable, Equatable {
        public let viewers: Int
        public let startedAt: Date?
        public let title: String
        public let gameID: String
        public let gameName: String

        public init(viewers: Int, startedAt: Date?, title: String, gameID: String, gameName: String) {
            self.viewers = viewers
            self.startedAt = startedAt
            self.title = title
            self.gameID = gameID
            self.gameName = gameName
        }
    }

    public nonisolated struct SubEmote: Sendable, Equatable, Hashable {
        public let id: String
        public let token: String
        public let tier: Int

        public init(id: String, token: String, tier: Int) {
            self.id = id
            self.token = token
            self.tier = tier
        }

        /// The emote's still picture: Twitch's `default` format is an animated GIF for an animated emote, and a rail
        /// of sixty of those decoded on the main thread held an iPhone XS for half a second as it came on screen.
        public func imageURL(dark: Bool) -> URL? {
            URL(string: "https://static-cdn.jtvnw.net/emoticons/v2/\(id)/static/\(dark ? "dark" : "light")/3.0")
        }
    }

    public let id: String
    public let login: String
    public let displayName: String
    public let bio: String
    public let createdAt: Date?
    public let avatarURL: URL?
    public let bannerURL: URL?
    public let colorHex: String?
    public let followers: Int?
    public let isPartner: Bool
    public let isAffiliate: Bool
    public let language: String
    public let lastLiveAt: Date?
    public let lastTitle: String
    public let lastGameName: String
    public let live: LiveNow?
    public let socials: [Social]
    public let panels: [Panel]
    public let broadcasts: [Broadcast]
    public let emotes: [SubEmote]
    public let topClipIDs: [String]

    public init(
        id: String, login: String, displayName: String, bio: String = "", createdAt: Date? = nil, avatarURL: URL? = nil,
        bannerURL: URL? = nil, colorHex: String? = nil, followers: Int? = nil, isPartner: Bool = false, isAffiliate: Bool = false,
        language: String = "", lastLiveAt: Date? = nil, lastTitle: String = "", lastGameName: String = "", live: LiveNow? = nil,
        socials: [Social] = [], panels: [Panel] = [], broadcasts: [Broadcast] = [], emotes: [SubEmote] = [], topClipIDs: [String] = []
    ) {
        self.id = id
        self.login = login
        self.displayName = displayName
        self.bio = bio
        self.createdAt = createdAt
        self.avatarURL = avatarURL
        self.bannerURL = bannerURL
        self.colorHex = colorHex
        self.followers = followers
        self.isPartner = isPartner
        self.isAffiliate = isAffiliate
        self.language = language
        self.lastLiveAt = lastLiveAt
        self.lastTitle = lastTitle
        self.lastGameName = lastGameName
        self.live = live
        self.socials = socials
        self.panels = panels
        self.broadcasts = broadcasts
        self.emotes = emotes
        self.topClipIDs = topClipIDs
    }
}

/// A category's numbers on Twitch right now, from the same GQL: who watches, who streams, who follows, and the week's
/// most watched clips.
public nonisolated struct TwitchGameStats: Sendable, Equatable {
    public let id: String
    public let name: String
    public let viewers: Int
    public let channels: Int
    public let followers: Int
    public let tags: [String]
    public let description: String
    public let topClipIDs: [String]
    /// The word the category's page on Twitch goes by, empty when Twitch did not say.
    public let slug: String

    public init(id: String, name: String, viewers: Int, channels: Int, followers: Int, tags: [String] = [], description: String = "", topClipIDs: [String] = [], slug: String = "") {
        self.id = id
        self.name = name
        self.viewers = viewers
        self.channels = channels
        self.followers = followers
        self.tags = tags
        self.description = description
        self.topClipIDs = topClipIDs
        self.slug = slug
    }
}

public nonisolated enum TwitchDetailGQL {
    static let profileQuery = """
    query EmbrProfile($login: String!) { user(login: $login) { id login displayName description createdAt bannerImageURL \
    profileImageURL(width: 300) primaryColorHex followers { totalCount } roles { isPartner isAffiliate } \
    lastBroadcast { startedAt title game { id name } } channel { socialMedias { name title url } } \
    panels { __typename ... on DefaultPanel { id title description imageURL linkURL } } \
    stream { id viewersCount createdAt title game { id name } } broadcastSettings { language } \
    videos(first: 50, type: ARCHIVE, sort: TIME) { edges { node { createdAt lengthSeconds game { id name boxArtURL(width: 144, height: 192) } } } } \
    subscriptionProducts { tier emotes { id token } } \
    clips(first: 12, criteria: { period: ALL_TIME, sort: VIEWS_DESC }) { edges { node { slug } } } } }
    """

    static let gameQuery = """
    query EmbrGame($id: ID!) { game(id: $id) { id name slug viewersCount broadcastersCount followersCount \
    tags(tagType: CONTENT) { localizedName } description \
    clips(first: 12, criteria: { period: LAST_WEEK, sort: VIEWS_DESC }) { edges { node { slug } } } } }
    """

    static let categoryQuery = """
    query EmbrCategory($slug: String!) { game(slug: $slug) { id name } }
    """

    static let slugQuery = """
    query EmbrSlug($id: ID!) { game(id: $id) { id name slug } }
    """

    public static func profileRequest(login: String) -> HTTPRequest {
        request(name: "EmbrProfile", query: profileQuery, variables: ["login": login])
    }

    public static func gameRequest(id: String) -> HTTPRequest {
        request(name: "EmbrGame", query: gameQuery, variables: ["id": id])
    }

    /// The category a link names by its address word.
    public static func categoryRequest(slug: String) -> HTTPRequest {
        request(name: "EmbrCategory", query: categoryQuery, variables: ["slug": slug])
    }

    /// The address word of a category, for a link to it.
    public static func slugRequest(id: String) -> HTTPRequest {
        request(name: "EmbrSlug", query: slugQuery, variables: ["id": id])
    }

    private static func request(name: String, query: String, variables: [String: String]) -> HTTPRequest {
        let body = (try? JSONSerialization.data(withJSONObject: ["operationName": name, "query": query, "variables": variables])) ?? Data()
        return HTTPRequest(
            method: .post,
            url: ChannelEventsGQL.endpoint,
            headers: ["Client-ID": GQLPlayback.webClientID, "Content-Type": "application/json"],
            body: body
        )
    }

    /// Reads a profile; nil when the user does not exist. Parts Twitch leaves out or refuses read as empty.
    public static func decodeProfile(_ data: Data) throws -> StreamerProfile? {
        let answer = try JSONDecoder().decode(ProfileAnswer.self, from: data)
        guard let user = answer.data?.user, let id = user.id, let login = user.login else { return nil }
        let broadcasts = (user.videos?.edges ?? []).compactMap { edge -> StreamerProfile.Broadcast? in
            guard let node = edge.node, let started = date(node.createdAt), let length = node.lengthSeconds, length > 0 else { return nil }
            return .init(startedAt: started, length: TimeInterval(length), gameID: node.game?.id ?? "", gameName: node.game?.name ?? "",
                         boxArtURL: node.game?.boxArtURL.flatMap(URL.init(string:)))
        }
        let panels = (user.panels ?? []).compactMap { panel -> StreamerProfile.Panel? in
            guard panel.__typename == "DefaultPanel", let id = panel.id else { return nil }
            let title = (panel.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let text = (panel.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let image = panel.imageURL.flatMap(URL.init(string:))
            guard !title.isEmpty || !text.isEmpty || image != nil else { return nil }
            return .init(id: id, title: title, text: text, imageURL: image, linkURL: webURL(panel.linkURL))
        }
        let emotes = (user.subscriptionProducts ?? []).flatMap { product in
            (product.emotes ?? []).compactMap { emote -> StreamerProfile.SubEmote? in
                guard let id = emote.id, let token = emote.token else { return nil }
                return .init(id: id, token: token, tier: (Int(product.tier ?? "") ?? 1000) / 1000)
            }
        }
        let live = user.stream.map { stream in
            StreamerProfile.LiveNow(viewers: stream.viewersCount ?? 0, startedAt: date(stream.createdAt), title: stream.title ?? "",
                                    gameID: stream.game?.id ?? "", gameName: stream.game?.name ?? "")
        }
        return StreamerProfile(
            id: id,
            login: login,
            displayName: user.displayName ?? login,
            bio: (user.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            createdAt: date(user.createdAt),
            avatarURL: user.profileImageURL.flatMap(URL.init(string:)),
            bannerURL: user.bannerImageURL.flatMap(URL.init(string:)),
            colorHex: user.primaryColorHex.flatMap { $0.count == 6 ? $0 : nil },
            followers: user.followers?.totalCount,
            isPartner: user.roles?.isPartner ?? false,
            isAffiliate: user.roles?.isAffiliate ?? false,
            language: (user.broadcastSettings?.language ?? "").lowercased(),
            lastLiveAt: date(user.lastBroadcast?.startedAt),
            lastTitle: user.lastBroadcast?.title ?? "",
            lastGameName: user.lastBroadcast?.game?.name ?? "",
            live: live,
            socials: (user.channel?.socialMedias ?? []).compactMap { social in
                guard let url = webURL(social.url) else { return nil }
                return .init(name: (social.name ?? "").lowercased(), title: social.title ?? social.name ?? url.host ?? "", url: url)
            },
            panels: panels,
            broadcasts: broadcasts,
            emotes: emotes.uniqued(),
            topClipIDs: (user.clips?.edges ?? []).compactMap { $0.node?.slug }
        )
    }

    /// Reads a category's numbers; nil when Twitch has no such category.
    public static func decodeGame(_ data: Data) throws -> TwitchGameStats? {
        let answer = try JSONDecoder().decode(GameAnswer.self, from: data)
        guard let game = answer.data?.game, let id = game.id else { return nil }
        return TwitchGameStats(
            id: id,
            name: game.name ?? "",
            viewers: game.viewersCount ?? 0,
            channels: game.broadcastersCount ?? 0,
            followers: game.followersCount ?? 0,
            tags: (game.tags ?? []).compactMap(\.localizedName),
            description: (game.description ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            topClipIDs: (game.clips?.edges ?? []).compactMap { $0.node?.slug },
            slug: game.slug ?? ""
        )
    }

    private static func webURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw.trimmingCharacters(in: .whitespaces)),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    private static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        if let date = fractional.date(from: raw) { return date }
        return plain.date(from: raw)
    }

    /// Safe to share: an `ISO8601DateFormatter` is thread-safe once configured, and these are configured once and only read.
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// Safe to share: an `ISO8601DateFormatter` is thread-safe once configured, and these are configured once and only read.
    nonisolated(unsafe) private static let plain = ISO8601DateFormatter()

    nonisolated struct GameRef: Decodable { let id: String?; let name: String?; let boxArtURL: String? }
    nonisolated struct Slug: Decodable { let slug: String? }
    nonisolated struct Edge<Node: Decodable>: Decodable { let node: Node? }
    nonisolated struct Connection<Node: Decodable>: Decodable { let edges: [Edge<Node>]? }

    nonisolated struct ProfileAnswer: Decodable {
        nonisolated struct Body: Decodable { let user: User? }
        let data: Body?
    }

    nonisolated struct User: Decodable {
        nonisolated struct Count: Decodable { let totalCount: Int? }
        nonisolated struct Roles: Decodable { let isPartner: Bool?; let isAffiliate: Bool? }
        nonisolated struct Last: Decodable { let startedAt: String?; let title: String?; let game: GameRef? }
        nonisolated struct SocialRef: Decodable { let name: String?; let title: String?; let url: String? }
        nonisolated struct Channel: Decodable { let socialMedias: [SocialRef]? }
        nonisolated struct PanelRef: Decodable {
            let __typename: String?
            let id: String?
            let title: String?
            let description: String?
            let imageURL: String?
            let linkURL: String?
        }
        nonisolated struct Stream: Decodable { let viewersCount: Int?; let createdAt: String?; let title: String?; let game: GameRef? }
        nonisolated struct Settings: Decodable { let language: String? }
        nonisolated struct Video: Decodable { let createdAt: String?; let lengthSeconds: Int?; let game: GameRef? }
        nonisolated struct EmoteRef: Decodable { let id: String?; let token: String? }
        nonisolated struct Product: Decodable { let tier: String?; let emotes: [EmoteRef]? }

        let id: String?
        let login: String?
        let displayName: String?
        let description: String?
        let createdAt: String?
        let bannerImageURL: String?
        let profileImageURL: String?
        let primaryColorHex: String?
        let followers: Count?
        let roles: Roles?
        let lastBroadcast: Last?
        let channel: Channel?
        let panels: [PanelRef]?
        let stream: Stream?
        let broadcastSettings: Settings?
        let videos: Connection<Video>?
        let subscriptionProducts: [Product]?
        let clips: Connection<Slug>?
    }

    nonisolated struct GameAnswer: Decodable {
        nonisolated struct Body: Decodable { let game: Game? }
        nonisolated struct Tag: Decodable { let localizedName: String? }
        nonisolated struct Game: Decodable {
            let id: String?
            let name: String?
            let slug: String?
            let viewersCount: Int?
            let broadcastersCount: Int?
            let followersCount: Int?
            let tags: [Tag]?
            let description: String?
            let clips: Connection<Slug>?
        }
        let data: Body?
    }
}
