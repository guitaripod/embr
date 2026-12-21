import Foundation

/// What Steam's store, its player counter and SteamSpy say about a game: the price where the viewer lives, Metacritic,
/// trailers AVPlayer can play, how many play it right now and what its reviewers think.
public nonisolated struct SteamGameDetail: Sendable, Equatable {
    public nonisolated struct Trailer: Sendable, Equatable, Hashable {
        public let name: String
        public let thumbnailURL: URL?
        public let streamURL: URL

        public init(name: String, thumbnailURL: URL?, streamURL: URL) {
            self.name = name
            self.thumbnailURL = thumbnailURL
            self.streamURL = streamURL
        }
    }

    public nonisolated struct Price: Sendable, Equatable {
        public let formatted: String
        public let original: String
        public let discountPercent: Int

        public init(formatted: String, original: String, discountPercent: Int) {
            self.formatted = formatted
            self.original = original
            self.discountPercent = discountPercent
        }
    }

    public let appID: Int
    public let isFree: Bool
    public let price: Price?
    public let metacritic: Int?
    public let metacriticURL: URL?
    public let recommendations: Int
    public let achievements: Int
    public let trailers: [Trailer]
    public let backgroundURL: URL?
    public let headerURL: URL?
    public let shortDescription: String
    public let controllerSupport: Bool
    public let systems: [String]

    public init(
        appID: Int, isFree: Bool = false, price: Price? = nil, metacritic: Int? = nil, metacriticURL: URL? = nil,
        recommendations: Int = 0, achievements: Int = 0, trailers: [Trailer] = [], backgroundURL: URL? = nil,
        headerURL: URL? = nil, shortDescription: String = "", controllerSupport: Bool = false, systems: [String] = []
    ) {
        self.appID = appID
        self.isFree = isFree
        self.price = price
        self.metacritic = metacritic
        self.metacriticURL = metacriticURL
        self.recommendations = recommendations
        self.achievements = achievements
        self.trailers = trailers
        self.backgroundURL = backgroundURL
        self.headerURL = headerURL
        self.shortDescription = shortDescription
        self.controllerSupport = controllerSupport
        self.systems = systems
    }

    public var storeURL: URL? { URL(string: "https://store.steampowered.com/app/\(appID)") }

    /// Steam's store page for one app, priced for `countryCode` (ISO 3166, as `Locale.region` gives it).
    public static func detailsURL(appID: Int, countryCode: String?) -> URL? {
        var components = URLComponents(string: "https://store.steampowered.com/api/appdetails")
        components?.queryItems = [URLQueryItem(name: "appids", value: String(appID))]
            + (countryCode.map { [URLQueryItem(name: "cc", value: $0.lowercased())] } ?? [])
        return components?.url
    }

    public static func playersURL(appID: Int) -> URL? {
        URL(string: "https://api.steampowered.com/ISteamUserStats/GetNumberOfCurrentPlayers/v1/?appid=\(appID)")
    }

    public static func reviewsURL(appID: Int) -> URL? {
        URL(string: "https://steamspy.com/api.php?request=appdetails&appid=\(appID)")
    }

    /// Reads `appdetails`; nil when Steam has no such app or will not sell it where the viewer lives.
    public static func decode(_ data: Data, appID: Int) throws -> SteamGameDetail? {
        let envelope = try JSONDecoder().decode([String: Envelope].self, from: data)
        guard let entry = envelope[String(appID)], entry.success, let app = entry.data else { return nil }
        let trailers = (app.movies ?? []).compactMap { movie -> Trailer? in
            guard let stream = (movie.hls_h264 ?? movie.mp4?.max).flatMap(URL.init(string:)) else { return nil }
            return Trailer(name: movie.name ?? "", thumbnailURL: movie.thumbnail.flatMap(URL.init(string:)), streamURL: stream)
        }
        let price = app.price_overview.map {
            Price(formatted: $0.final_formatted ?? "", original: $0.initial_formatted ?? "", discountPercent: $0.discount_percent ?? 0)
        }
        let platforms = app.platforms
        let systems = [
            platforms?.windows == true ? "Windows" : nil,
            platforms?.mac == true ? "macOS" : nil,
            platforms?.linux == true ? "Linux" : nil,
        ].compactMap { $0 }
        return SteamGameDetail(
            appID: appID,
            isFree: app.is_free ?? false,
            price: price?.formatted.isEmpty == false ? price : nil,
            metacritic: app.metacritic?.score,
            metacriticURL: app.metacritic?.url.flatMap(URL.init(string:)),
            recommendations: app.recommendations?.total ?? 0,
            achievements: app.achievements?.total ?? 0,
            trailers: trailers,
            backgroundURL: (app.background_raw ?? app.background).flatMap(URL.init(string:)),
            headerURL: app.header_image.flatMap(URL.init(string:)),
            shortDescription: decodeEntities(app.short_description ?? ""),
            controllerSupport: app.controller_support == "full",
            systems: systems
        )
    }

    /// Reads Steam's player counter; nil when it does not count the app.
    public static func decodePlayers(_ data: Data) -> Int? {
        guard let answer = try? JSONDecoder().decode(PlayersEnvelope.self, from: data), answer.response.result == 1 else { return nil }
        return answer.response.player_count
    }

    nonisolated struct Envelope: Decodable {
        let success: Bool
        let data: App?
    }

    nonisolated struct App: Decodable {
        let is_free: Bool?
        let short_description: String?
        let header_image: String?
        let background: String?
        let background_raw: String?
        let controller_support: String?
        let price_overview: PriceOverview?
        let metacritic: Metacritic?
        let recommendations: Total?
        let achievements: Total?
        let movies: [Movie]?
        let platforms: Platforms?
    }

    nonisolated struct PriceOverview: Decodable {
        let final_formatted: String?
        let initial_formatted: String?
        let discount_percent: Int?
    }

    nonisolated struct Metacritic: Decodable { let score: Int?; let url: String? }
    nonisolated struct Total: Decodable { let total: Int? }
    nonisolated struct Platforms: Decodable { let windows: Bool?; let mac: Bool?; let linux: Bool? }
    nonisolated struct MovieFiles: Decodable { let max: String? }

    nonisolated struct Movie: Decodable {
        let name: String?
        let thumbnail: String?
        let hls_h264: String?
        let mp4: MovieFiles?
    }

    nonisolated struct PlayersEnvelope: Decodable {
        nonisolated struct Body: Decodable { let player_count: Int?; let result: Int? }
        let response: Body
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#039;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}

/// Steam's reviews for a game as SteamSpy counts them, and the words Steam's store puts on that share.
public nonisolated struct SteamReviews: Sendable, Equatable {
    public nonisolated enum Verdict: String, Sendable, Equatable {
        case overwhelminglyPositive, veryPositive, positive, mostlyPositive, mixed, mostlyNegative, negative, veryNegative, overwhelminglyNegative
    }

    public let positive: Int
    public let negative: Int
    public let owners: String
    public let averageMinutes: Int

    public init(positive: Int, negative: Int, owners: String = "", averageMinutes: Int = 0) {
        self.positive = positive
        self.negative = negative
        self.owners = owners
        self.averageMinutes = averageMinutes
    }

    public var total: Int { positive + negative }

    /// The share of reviews that recommend the game, 0 to 100.
    public var percentPositive: Int? {
        guard total > 0 else { return nil }
        return Int((Double(positive) / Double(total) * 100).rounded())
    }

    /// Steam's own label for a share of positive reviews and how many there are.
    public var verdict: Verdict? {
        guard let percent = percentPositive, total >= 10 else { return nil }
        switch percent {
        case 95...: return total >= 500 ? .overwhelminglyPositive : .veryPositive
        case 80..<95: return total >= 50 ? .veryPositive : .positive
        case 70..<80: return .mostlyPositive
        case 40..<70: return .mixed
        case 20..<40: return .mostlyNegative
        default: return total >= 500 ? .overwhelminglyNegative : (total >= 50 ? .veryNegative : .negative)
        }
    }

    /// The owners range SteamSpy guesses, as "20,000,000 .. 50,000,000"; nil when it has none worth showing.
    public var ownersRange: (low: Int, high: Int)? {
        let parts = owners.components(separatedBy: "..").map { Int($0.filter(\.isNumber)) ?? -1 }
        guard parts.count == 2, parts[0] >= 0, parts[1] > 0 else { return nil }
        return (parts[0], parts[1])
    }

    public static func decode(_ data: Data) -> SteamReviews? {
        guard let spy = try? JSONDecoder().decode(Spy.self, from: data) else { return nil }
        let reviews = SteamReviews(positive: spy.positive ?? 0, negative: spy.negative ?? 0, owners: spy.owners ?? "", averageMinutes: spy.average_forever ?? 0)
        return reviews.total > 0 ? reviews : nil
    }

    nonisolated struct Spy: Decodable {
        let positive: Int?
        let negative: Int?
        let owners: String?
        let average_forever: Int?
    }
}
