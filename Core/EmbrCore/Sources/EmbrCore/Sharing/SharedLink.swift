import Foundation

/// A page of embr.midgarcorp.cc and the place in Embr it stands for. The site keeps Twitch's own addresses with another
/// host in front, so one reading covers a link of Embr's, one of Twitch's and the `embr://` form the site's buttons use.
/// Mirrors `services/embr-link/src/links.ts`, and both are tested on the same addresses.
public nonisolated enum SharedLink: Sendable, Hashable {
    case channel(String)
    case clip(slug: String, login: String?)
    case video(id: String, at: Int?)
    case category(String)
    case lineup([String])

    public static let host = "embr.midgarcorp.cc"
    /// How many channels a lineup holds.
    public static let lineupLimit = 12

    /// First words of a path that mean something on the site or on Twitch, so none of them is a channel.
    private static let reserved: Set<String> = [
        "api", "app", "clip", "clips", "directory", "downloads", "fonts", "go", "jobs", "lineup", "og", "p", "popout", "search", "settings",
        "store", "subscriptions", "turbo", "video", "videos", "wallet",
    ]

    /// The rooms of a channel's page on Twitch, which all lead to the channel here.
    private static let channelRooms: Set<String> = [
        "about", "chat", "clips", "collections", "followers", "following", "home", "schedule", "videos",
    ]

    /// Reads what somebody typed or pasted: any Twitch address, one of the site's, or a bare channel name.
    public init?(typed text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bare = (trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed).lowercased()
        if Self.isChannel(bare) {
            self = .channel(bare)
            return
        }
        guard let url = Self.address(in: trimmed) else { return nil }
        self.init(url)
    }

    /// The web address somebody pasted, with or without its https, or nil for anything that is only words.
    public static func address(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("."), trimmed.contains("/"), !trimmed.contains(where: \.isWhitespace) else { return nil }
        let isWhole = trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://")
        return URL(string: isWhole ? trimmed : "https://\(trimmed)")
    }

    /// Reads a link: one of the site's pages, any address of Twitch's that names something, or `embr://`.
    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = parts.host?.lowercased() else { return nil }
        let path = parts.percentEncodedPath.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
        let query = { (name: String) in parts.queryItems?.first { $0.name == name }?.value }
        let target: SharedLink?
        switch parts.scheme?.lowercased() {
        case "embr":
            target = Self.inApp(kind: host, value: path.first ?? "", at: query("t"))
        case "https", "http":
            switch host {
            case Self.host, "twitch.tv", "www.twitch.tv", "m.twitch.tv", "go.twitch.tv":
                target = Self.page(path, at: query("t"))
            case "clips.twitch.tv":
                target = Self.clip(path.first == "embed" ? query("clip") : path.first, of: nil)
            case "player.twitch.tv":
                target = Self.embedded(channel: query("channel"), video: query("video"), at: query("t"))
            default:
                target = nil
            }
        default:
            target = nil
        }
        guard let target else { return nil }
        self = target
    }

    /// The channels of a lineup, each once, in the order they were put.
    public static func lineup(of names: some Sequence<String>) -> SharedLink? {
        var seen: Set<String> = []
        let logins = names
            .map { ($0.hasPrefix("@") ? String($0.dropFirst()) : $0).lowercased() }
            .filter { isLogin($0) && seen.insert($0).inserted }
        return logins.isEmpty ? nil : .lineup(Array(logins.prefix(lineupLimit)))
    }

    /// The page's address below its host, the same as Twitch's own.
    public var path: String {
        switch self {
        case .channel(let login): "/\(login)"
        case .clip(let slug, let login): login.map { "/\($0)/clip/\(slug)" } ?? "/clip/\(slug)"
        case .video(let id, let at): "/videos/\(id)\(Self.moment(at))"
        case .category(let slug): "/directory/category/\(slug)"
        case .lineup(let logins): "/lineup/\(logins.joined(separator: "+"))"
        }
    }

    /// The page on the web, with the chat the link carries; a lineup says who sent it instead.
    public func url(lines: [SharedLine] = [], from sender: String? = nil) -> URL {
        var query = lines.suffix(SharedLine.limit).map { "c=\(Self.escaped($0.value))" }
        if case .lineup = self, let sender, let name = SharedLine.name(sender) { query = ["by=\(Self.escaped(name))"] }
        let mark = path.contains("?") ? "&" : "?"
        return URL(string: "https://\(Self.host)\(path)\(query.isEmpty ? "" : mark + query.joined(separator: "&"))") ?? Self.home
    }

    /// The same thing on Twitch; a lineup is only Embr's.
    public var twitchURL: URL? {
        switch self {
        case .lineup: nil
        case .clip(let slug, nil): URL(string: "https://clips.twitch.tv/\(slug)")
        default: URL(string: "https://www.twitch.tv\(path)")
        }
    }

    /// The form that opens Embr itself, which every version in the App Store reads for a channel.
    public var appURL: URL? {
        switch self {
        case .channel(let login): URL(string: "embr://channel/\(login)")
        case .clip(let slug, _): URL(string: "embr://clip/\(slug)")
        case .video(let id, let at): URL(string: "embr://videos/\(id)\(Self.moment(at))")
        case .category(let slug): URL(string: "embr://category/\(slug)")
        case .lineup(let logins): URL(string: "embr://lineup/\(logins.joined(separator: "+"))")
        }
    }

    /// The address as people type it, without what every address starts with.
    public var spoken: String { Self.host + path }

    /// "2h55m26s", as Twitch writes a moment in a video.
    public static func clock(_ seconds: Int) -> String {
        let (hours, minutes) = (seconds / 3600, seconds % 3600 / 60)
        return "\(hours > 0 ? "\(hours)h" : "")\(hours > 0 || minutes > 0 ? "\(minutes)m" : "")\(seconds % 60)s"
    }

    /// Seconds from "2h55m26s", "175m", "90s" or "90".
    public static func seconds(_ text: String?) -> Int? {
        guard let text, let match = text.wholeMatch(of: /(?:(\d{1,3})h)?(?:(\d{1,4})m)?(?:(\d{1,6})s?)?/) else { return nil }
        let value = { (part: Substring?) in part.flatMap { Int($0) } ?? 0 }
        let total = value(match.1) * 3600 + value(match.2) * 60 + value(match.3)
        return total > 0 && total < 360_000 ? total : nil
    }

    /// Twitch's address word for a category as its older links name it: "Baldur's Gate 3" is "baldurs-gate-3". A few have
    /// one nobody could guess ("Overwatch" is "overwatch-2"), so a category is shared by the word Twitch itself gives.
    static func slug(of category: String) -> String {
        category.lowercased()
            .folding(options: .diacriticInsensitive, locale: nil)
            .filter { $0 != "'" && $0 != "’" }
            .replacingOccurrences(of: "&", with: " and ")
            .split { !$0.isASCII || !($0.isLetter || $0.isNumber) }
            .joined(separator: "-")
    }

    private static let home = URL(string: "https://\(host)")!

    private static func moment(_ seconds: Int?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        return "?t=\(clock(seconds))"
    }

    private static func escaped(_ value: String) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~:")
        return value.addingPercentEncoding(withAllowedCharacters: plain) ?? ""
    }

    private static func isLogin(_ value: String) -> Bool {
        value.wholeMatch(of: /[a-z0-9][a-z0-9_]{0,24}/) != nil
    }

    private static func isChannel(_ value: String) -> Bool {
        isLogin(value) && !reserved.contains(value)
    }

    private static func page(_ path: [String], at time: String?) -> SharedLink? {
        guard let first = path.first?.lowercased() else { return nil }
        switch (first, path.count) {
        case ("videos", 2): return video(path[1], at: time)
        case ("clip", 2): return clip(path[1], of: nil)
        case ("lineup", 2): return lineup(of: split(path[1]))
        case ("directory", 3) where path[1] == "category": return category(named: path[2])
        case ("directory", 3) where path[1] == "game": return category(named: slug(of: path[2]))
        default: break
        }
        guard isChannel(first) else { return nil }
        if path.count == 1 || (path.count == 2 && channelRooms.contains(path[1])) { return .channel(first) }
        guard path.count == 3 else { return nil }
        if path[1] == "clip" { return clip(path[2], of: first) }
        return path[1] == "v" || path[1] == "video" ? video(path[2], at: time) : nil
    }

    private static func inApp(kind: String, value: String, at time: String?) -> SharedLink? {
        switch kind {
        case "channel": isChannel(value.lowercased()) ? .channel(value.lowercased()) : nil
        case "clip": clip(value, of: nil)
        case "videos": video(value, at: time)
        case "category": category(named: value)
        case "lineup": lineup(of: split(value))
        default: nil
        }
    }

    private static func embedded(channel: String?, video id: String?, at time: String?) -> SharedLink? {
        if let channel = channel?.lowercased(), isChannel(channel) { return .channel(channel) }
        return id.flatMap { video($0.hasPrefix("v") ? String($0.dropFirst()) : $0, at: time) }
    }

    private static func clip(_ slug: String?, of login: String?) -> SharedLink? {
        guard let slug, slug.wholeMatch(of: /[A-Za-z0-9_\-]{4,120}/) != nil else { return nil }
        return .clip(slug: slug, login: login)
    }

    private static func video(_ id: String, at time: String?) -> SharedLink? {
        id.wholeMatch(of: /[0-9]{5,14}/) != nil ? .video(id: id, at: seconds(time)) : nil
    }

    private static func category(named slug: String) -> SharedLink? {
        slug.wholeMatch(of: /[a-z0-9][a-z0-9\-]{0,119}/) != nil ? .category(slug) : nil
    }

    private static func split(_ names: String) -> [String] {
        names.split { $0 == "+" || $0 == "," || $0.isWhitespace }.map(String.init)
    }
}
