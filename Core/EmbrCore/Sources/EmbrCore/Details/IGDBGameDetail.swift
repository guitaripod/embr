import Foundation

/// Everything IGDB knows about one game that a game page shows, read from one `multiquery` request: the game with its
/// art, companies and links, how long it takes to beat, and the ids it has on the stores.
public nonisolated struct IGDBGameDetail: Sendable, Equatable {
    public nonisolated struct Video: Sendable, Equatable, Hashable {
        public let name: String
        public let youTubeID: String

        public init(name: String, youTubeID: String) {
            self.name = name
            self.youTubeID = youTubeID
        }

        public var watchURL: URL? { URL(string: "https://www.youtube.com/watch?v=\(youTubeID)") }
        public var thumbnailURL: URL? { URL(string: "https://i.ytimg.com/vi/\(youTubeID)/hqdefault.jpg") }
    }

    public nonisolated struct RelatedGame: Sendable, Equatable, Hashable {
        public let igdbID: Int
        public let name: String
        public let coverImageID: String?

        public init(igdbID: Int, name: String, coverImageID: String?) {
            self.igdbID = igdbID
            self.name = name
            self.coverImageID = coverImageID
        }
    }

    public nonisolated struct Website: Sendable, Equatable, Hashable {
        public let kind: WebsiteKind
        public let url: URL

        public init(kind: WebsiteKind, url: URL) {
            self.kind = kind
            self.url = url
        }
    }

    public nonisolated enum WebsiteKind: Int, Sendable, Equatable, Hashable, CaseIterable {
        case official = 1
        case communityWiki = 2
        case wikipedia = 3
        case facebook = 4
        case twitter = 5
        case twitch = 6
        case instagram = 8
        case youTube = 9
        case appStoreIPhone = 10
        case appStoreIPad = 11
        case googlePlay = 12
        case steam = 13
        case reddit = 14
        case itch = 15
        case epic = 16
        case gog = 17
        case discord = 18
        case bluesky = 19
        case xbox = 22
        case playStation = 23
        case nintendo = 24
        case meta = 25
        case gameJolt = 26
        case other = 0

        /// The order links are listed in: where to buy and the official site first, then community, then social.
        public var rank: Int {
            switch self {
            case .official: 0
            case .steam: 1
            case .playStation: 2
            case .xbox: 3
            case .nintendo: 4
            case .epic: 5
            case .gog: 6
            case .appStoreIPhone, .appStoreIPad: 7
            case .googlePlay, .itch, .gameJolt, .meta: 8
            case .communityWiki: 9
            case .discord: 10
            case .reddit: 11
            case .youTube: 12
            case .twitter, .bluesky: 13
            case .instagram, .facebook: 14
            case .wikipedia, .twitch, .other: 20
            }
        }
    }

    public nonisolated struct TimeToBeat: Sendable, Equatable {
        public let hastily: TimeInterval?
        public let normally: TimeInterval?
        public let completely: TimeInterval?
        public let submissions: Int

        public init(hastily: TimeInterval?, normally: TimeInterval?, completely: TimeInterval?, submissions: Int) {
            self.hastily = hastily
            self.normally = normally
            self.completely = completely
            self.submissions = submissions
        }

        public var isEmpty: Bool { hastily == nil && normally == nil && completely == nil }
    }

    public let igdbID: Int
    public let name: String
    public let summary: String
    public let storyline: String
    public let firstRelease: Date?
    public let genres: [String]
    public let themes: [String]
    public let platforms: [String]
    public let modes: [String]
    public let perspectives: [String]
    public let developers: [String]
    public let publishers: [String]
    public let engines: [String]
    public let franchises: [String]
    public let criticScore: Double?
    public let criticCount: Int
    public let playerScore: Double?
    public let playerCount: Int
    public let coverImageID: String?
    public let artworkImageIDs: [String]
    public let screenshotImageIDs: [String]
    public let videos: [Video]
    public let websites: [Website]
    public let similar: [RelatedGame]
    public let expansions: [RelatedGame]
    public let timeToBeat: TimeToBeat?
    public let steamAppID: Int?
    public let pageURL: URL?

    public init(
        igdbID: Int, name: String, summary: String = "", storyline: String = "", firstRelease: Date? = nil,
        genres: [String] = [], themes: [String] = [], platforms: [String] = [], modes: [String] = [], perspectives: [String] = [],
        developers: [String] = [], publishers: [String] = [], engines: [String] = [], franchises: [String] = [],
        criticScore: Double? = nil, criticCount: Int = 0, playerScore: Double? = nil, playerCount: Int = 0,
        coverImageID: String? = nil, artworkImageIDs: [String] = [], screenshotImageIDs: [String] = [], videos: [Video] = [],
        websites: [Website] = [], similar: [RelatedGame] = [], expansions: [RelatedGame] = [], timeToBeat: TimeToBeat? = nil,
        steamAppID: Int? = nil, pageURL: URL? = nil
    ) {
        self.igdbID = igdbID
        self.name = name
        self.summary = summary
        self.storyline = storyline
        self.firstRelease = firstRelease
        self.genres = genres
        self.themes = themes
        self.platforms = platforms
        self.modes = modes
        self.perspectives = perspectives
        self.developers = developers
        self.publishers = publishers
        self.engines = engines
        self.franchises = franchises
        self.criticScore = criticScore
        self.criticCount = criticCount
        self.playerScore = playerScore
        self.playerCount = playerCount
        self.coverImageID = coverImageID
        self.artworkImageIDs = artworkImageIDs
        self.screenshotImageIDs = screenshotImageIDs
        self.videos = videos
        self.websites = websites
        self.similar = similar
        self.expansions = expansions
        self.timeToBeat = timeToBeat
        self.steamAppID = steamAppID
        self.pageURL = pageURL
    }

    /// IGDB's named image sizes: `cover_big` 264×374, `screenshot_big` 889×500, `720p`, `1080p`.
    public static func imageURL(_ imageID: String, size: String) -> URL? {
        URL(string: "https://images.igdb.com/igdb/image/upload/t_\(size)/\(imageID).jpg")
    }

    /// The wide picture behind the page's title: an artwork if the game has one, else a screenshot.
    public var backdropImageID: String? { artworkImageIDs.first ?? screenshotImageIDs.first }

    /// The Wikipedia article, which stands in when Grokipedia has no page about the game.
    public var wikipediaURL: URL? { websites.first { $0.kind == .wikipedia }?.url }

    /// The links worth showing, at most one of each kind, in ``WebsiteKind/rank`` order.
    public var orderedWebsites: [Website] {
        var seen = Set<WebsiteKind>()
        return websites
            .filter { $0.kind != .twitch && $0.kind != .wikipedia }
            .sorted { $0.kind.rank < $1.kind.rank }
            .filter { seen.insert($0.kind == .appStoreIPad ? .appStoreIPhone : $0.kind).inserted }
    }
}

public nonisolated enum IGDBGameQuery {
    public static let endpoint = URL(string: "https://api.igdb.com/v4/multiquery")!

    /// External game sources IGDB uses for Steam.
    static let steamSource = 1

    /// The `multiquery` body for one game: the game itself, its time to beat and its Steam id.
    public static func body(igdbID: Int) -> String {
        let fields = [
            "name", "summary", "storyline", "first_release_date", "genres.name", "themes.name", "platforms.name",
            "platforms.abbreviation", "game_modes.name", "player_perspectives.name", "involved_companies.company.name",
            "involved_companies.developer", "involved_companies.publisher", "game_engines.name", "franchises.name",
            "collections.name", "aggregated_rating", "aggregated_rating_count", "rating", "rating_count", "cover.image_id",
            "artworks.image_id", "artworks.width", "artworks.height", "screenshots.image_id", "videos.video_id", "videos.name", "websites.url", "websites.type",
            "similar_games.name", "similar_games.cover.image_id", "expansions.name", "expansions.cover.image_id",
            "standalone_expansions.name", "standalone_expansions.cover.image_id", "url",
        ].joined(separator: ",")
        return """
        query games "game" { fields \(fields); where id = \(igdbID); };
        query game_time_to_beats "ttb" { fields hastily,normally,completely,count; where game_id = \(igdbID); };
        query external_games "steam" { fields uid,external_game_source; where game = \(igdbID) & external_game_source = \(steamSource); limit 5; };
        """
    }

    /// Reads the `multiquery` answer; nil when IGDB has no such game.
    public static func decode(_ data: Data) throws -> IGDBGameDetail? {
        let results = try JSONDecoder().decode([Named].self, from: data)
        guard let game = results.first(where: { $0.name == "game" })?.games?.first else { return nil }
        let ttb = results.first { $0.name == "ttb" }?.timeToBeat?.first
        let steam = results.first { $0.name == "steam" }?.external?.compactMap { Int($0.uid ?? "") }.first
        let companies = game.involved_companies ?? []
        return IGDBGameDetail(
            igdbID: game.id,
            name: game.name ?? "",
            summary: clean(game.summary),
            storyline: clean(game.storyline),
            firstRelease: game.first_release_date.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            genres: names(game.genres).map(shortGenre),
            themes: names(game.themes),
            platforms: (game.platforms ?? []).compactMap { $0.abbreviation ?? $0.name }.uniqued(),
            modes: names(game.game_modes),
            perspectives: names(game.player_perspectives),
            developers: companies.filter { $0.developer == true }.compactMap(\.company?.name).uniqued(),
            publishers: companies.filter { $0.publisher == true }.compactMap(\.company?.name).uniqued(),
            engines: names(game.game_engines),
            franchises: (names(game.franchises) + names(game.collections)).uniqued(),
            criticScore: (game.aggregated_rating_count ?? 0) > 0 ? game.aggregated_rating : nil,
            criticCount: game.aggregated_rating_count ?? 0,
            playerScore: (game.rating_count ?? 0) > 0 ? game.rating : nil,
            playerCount: game.rating_count ?? 0,
            coverImageID: game.cover?.image_id,
            artworkImageIDs: (game.artworks ?? []).filter(isWidePicture).sorted { ($0.width ?? 0) > ($1.width ?? 0) }.compactMap(\.image_id),
            screenshotImageIDs: (game.screenshots ?? []).compactMap(\.image_id),
            videos: (game.videos ?? []).compactMap { video in
                guard let id = video.video_id, !id.isEmpty else { return nil }
                return .init(name: video.name ?? "", youTubeID: id)
            },
            websites: (game.websites ?? []).compactMap { site in
                guard let raw = site.url, let url = URL(string: raw), url.scheme?.hasPrefix("http") == true else { return nil }
                return .init(kind: IGDBGameDetail.WebsiteKind(rawValue: site.type ?? 0) ?? .other, url: url)
            },
            similar: related(game.similar_games),
            expansions: related((game.expansions ?? []) + (game.standalone_expansions ?? [])),
            timeToBeat: ttb.map {
                .init(hastily: seconds($0.hastily), normally: seconds($0.normally), completely: seconds($0.completely), submissions: $0.count ?? 0)
            }.flatMap { $0.isEmpty ? nil : $0 },
            steamAppID: steam,
            pageURL: game.url.flatMap(URL.init(string:))
        )
    }

    /// IGDB spells a few genres out at length; the page's chips use the names people say.
    static func shortGenre(_ name: String) -> String {
        switch name {
        case "Role-playing (RPG)": "RPG"
        case "Real Time Strategy (RTS)": "RTS"
        case "Turn-based strategy (TBS)": "Turn-based strategy"
        case "Hack and slash/Beat 'em up": "Hack and slash"
        case "Point-and-click": "Point and click"
        case "Massively Multiplayer Online (MMO)": "MMO"
        case "Multiplayer Online Battle Arena (MOBA)": "MOBA"
        default: name
        }
    }

    /// Artworks include logos, tall posters and near-blank strips; only a picture at least 1,000 pixels wide and between
    /// 4:3 and 3.2:1 (a store's library hero) is worth putting behind a title.
    static func isWidePicture(_ image: ImageRef) -> Bool {
        guard let width = image.width, let height = image.height, height > 0, width >= 1000 else { return false }
        let aspect = Double(width) / Double(height)
        return aspect >= 1.3 && aspect <= 3.2
    }

    private static func seconds(_ value: Int?) -> TimeInterval? {
        guard let value, value > 0 else { return nil }
        return TimeInterval(value)
    }

    private static func clean(_ text: String?) -> String {
        (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func names(_ list: [NamedRef]?) -> [String] {
        (list ?? []).compactMap(\.name).filter { !$0.isEmpty }.uniqued()
    }

    private static func related(_ list: [RelatedRef]?) -> [IGDBGameDetail.RelatedGame] {
        (list ?? []).compactMap { ref in
            guard let name = ref.name, !name.isEmpty else { return nil }
            return .init(igdbID: ref.id, name: name, coverImageID: ref.cover?.image_id)
        }
    }

    nonisolated struct Named: Decodable {
        let name: String
        let games: [Game]?
        let timeToBeat: [TimeToBeatRow]?
        let external: [External]?

        enum CodingKeys: String, CodingKey { case name, result }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decode(String.self, forKey: .name)
            games = name == "game" ? try? container.decode([Game].self, forKey: .result) : nil
            timeToBeat = name == "ttb" ? try? container.decode([TimeToBeatRow].self, forKey: .result) : nil
            external = name == "steam" ? try? container.decode([External].self, forKey: .result) : nil
        }
    }

    nonisolated struct NamedRef: Decodable { let name: String? }
    nonisolated struct ImageRef: Decodable { let image_id: String?; let width: Int?; let height: Int? }
    nonisolated struct PlatformRef: Decodable { let name: String?; let abbreviation: String? }
    nonisolated struct CompanyRef: Decodable { let name: String? }
    nonisolated struct Involved: Decodable { let company: CompanyRef?; let developer: Bool?; let publisher: Bool? }
    nonisolated struct VideoRef: Decodable { let name: String?; let video_id: String? }
    nonisolated struct WebsiteRef: Decodable { let url: String?; let type: Int? }
    nonisolated struct RelatedRef: Decodable { let id: Int; let name: String?; let cover: ImageRef? }
    nonisolated struct TimeToBeatRow: Decodable { let hastily: Int?; let normally: Int?; let completely: Int?; let count: Int? }
    nonisolated struct External: Decodable { let uid: String? }

    nonisolated struct Game: Decodable {
        let id: Int
        let name: String?
        let summary: String?
        let storyline: String?
        let first_release_date: Int?
        let genres: [NamedRef]?
        let themes: [NamedRef]?
        let platforms: [PlatformRef]?
        let game_modes: [NamedRef]?
        let player_perspectives: [NamedRef]?
        let involved_companies: [Involved]?
        let game_engines: [NamedRef]?
        let franchises: [NamedRef]?
        let collections: [NamedRef]?
        let aggregated_rating: Double?
        let aggregated_rating_count: Int?
        let rating: Double?
        let rating_count: Int?
        let cover: ImageRef?
        let artworks: [ImageRef]?
        let screenshots: [ImageRef]?
        let videos: [VideoRef]?
        let websites: [WebsiteRef]?
        let similar_games: [RelatedRef]?
        let expansions: [RelatedRef]?
        let standalone_expansions: [RelatedRef]?
        let url: String?
    }
}

extension Array where Element: Hashable {
    /// The elements in order with later repeats dropped.
    nonisolated func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
