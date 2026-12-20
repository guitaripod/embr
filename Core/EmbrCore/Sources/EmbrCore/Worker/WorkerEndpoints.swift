import Foundation

public struct WorkerEndpoints: Sendable {
    public let baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    /// The Twitch sign-in link; `moderator` also asks for the scopes Moderator Tools needs, and `scopes` asks for an
    /// explicit list on top of the viewer's (Embr Studio's chosen features), taking the place of `moderator`.
    public func loginURL(redirectURI: String, state: String, moderator: Bool = false, scopes: [String]? = nil) -> HTTPRequest {
        let asked = scopes.map { $0.joined(separator: " ") } ?? (moderator ? "moderator" : nil)
        let url = QueryEncoder.url(
            path("/auth/login-url"),
            items: [("redirectURI", redirectURI), ("state", state), ("scopes", asked)]
        ) ?? baseURL.appendingPathComponent("auth/login-url")
        return HTTPRequest(method: .get, url: url)
    }

    public func exchange(code: String, redirectURI: String) -> HTTPRequest {
        jsonPost("/auth/exchange", body: WorkerAPI.ExchangeRequest(code: code, redirectURI: redirectURI))
    }

    public func refresh(refreshToken: String) -> HTTPRequest {
        jsonPost("/auth/refresh", body: WorkerAPI.RefreshRequest(refreshToken: refreshToken))
    }

    public func appToken() -> HTTPRequest {
        HTTPRequest(method: .get, url: url(for: "/auth/app-token"))
    }

    public func report(_ body: WorkerAPI.ReportRequest) -> HTTPRequest {
        jsonPost("/report", body: body)
    }

    public func playbackLive(login: String) -> HTTPRequest {
        HTTPRequest(method: .get, url: url(for: "/playback/\(escape(login))"))
    }

    /// A Founding Member's live playback request, which also asks for the session's Hyper Low Latency link with the
    /// supporter purchase as proof.
    public func playbackLive(login: String, purchaseProof: String) -> HTTPRequest {
        playbackLive(login: login, hyper: .member(proof: purchaseProof))
    }

    /// A live playback request that also asks for the session's Hyper Low Latency link, as a Founding Member or as the
    /// day's taste.
    public func playbackLive(login: String, hyper: HyperPass) -> HTTPRequest {
        jsonPost("/playback/\(escape(login))", body: WorkerAPI.HyperPlaybackRequest(pass: hyper))
    }

    public func playbackVOD(id: String) -> HTTPRequest {
        HTTPRequest(method: .get, url: url(for: "/playback/vod/\(escape(id))"))
    }

    public func vodComments(id: String, offset: Int) -> HTTPRequest {
        let url = QueryEncoder.url(
            path("/vod/\(escape(id))/comments"),
            items: [("offset", String(max(0, offset)))]
        ) ?? self.url(for: "/vod/\(escape(id))/comments")
        return HTTPRequest(method: .get, url: url)
    }

    public func playbackClip(slug: String) -> HTTPRequest {
        HTTPRequest(method: .get, url: url(for: "/playback/clip/\(escape(slug))"))
    }

    /// The running poll and prediction, with a just-finished poll's result kept (`results=1`; older apps leave it out
    /// and see only running polls).
    public func channelEvents(login: String) -> HTTPRequest {
        let url = QueryEncoder.url(
            path("/events/\(escape(login))"),
            items: [("results", "1")]
        ) ?? self.url(for: "/events/\(escape(login))")
        return HTTPRequest(method: .get, url: url)
    }

    public func appConfig() -> HTTPRequest {
        HTTPRequest(method: .get, url: url(for: "/config"))
    }

    public static func decodeChannelEvents(_ data: Data) throws -> ChannelEvents {
        try TwitchJSON.decode(ChannelEvents.self, from: data)
    }

    public static func decodeAppConfig(_ data: Data) throws -> WorkerAPI.AppConfig {
        try TwitchJSON.decode(WorkerAPI.AppConfig.self, from: data)
    }

    public static func decodeToken(_ data: Data) throws -> WorkerAPI.TokenResponse {
        try TwitchJSON.decode(WorkerAPI.TokenResponse.self, from: data)
    }

    public static func decodePlayback(_ data: Data) throws -> WorkerAPI.PlaybackResponse {
        try TwitchJSON.decode(WorkerAPI.PlaybackResponse.self, from: data)
    }

    public static func decodeVodComments(_ data: Data) throws -> VodCommentsPage {
        try TwitchJSON.decode(VodCommentsPage.self, from: data)
    }

    private func jsonPost(_ relativePath: String, body: some Encodable) -> HTTPRequest {
        let data = try? TwitchJSON.encoder.encode(body)
        return HTTPRequest(
            method: .post,
            url: url(for: relativePath),
            headers: ["Content-Type": "application/json"],
            body: data
        )
    }

    private func url(for relativePath: String) -> URL {
        URL(string: path(relativePath)) ?? baseURL.appendingPathComponent(String(relativePath.drop(while: { $0 == "/" })))
    }

    private func path(_ relativePath: String) -> String {
        let trimmed = baseURL.absoluteString.hasSuffix("/")
            ? String(baseURL.absoluteString.dropLast())
            : baseURL.absoluteString
        return trimmed + relativePath
    }

    private func escape(_ component: String) -> String {
        component.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? component
    }
}
