import Foundation

/// The recording Twitch is writing while a stream is live, where the streamer keeps their past broadcasts: 53 in 100 of
/// 570 big streams had one, and 3 of 22 looked into were for subscribers only (2026-12-22). It holds everything from the
/// stream's beginning to about half a minute ago, on the same clock as the live picture.
public nonisolated struct RunningRecording: Sendable, Equatable {
    public let id: String
    public let createdAt: Date

    /// How long before Twitch enters a recording its first picture was made, for the one in four whose playlists carry no
    /// dates. Measured against chat and live sound: 3 seconds, within 0.7.
    static let head: Double = 3

    public init(id: String, createdAt: Date) {
        self.id = id
        self.createdAt = createdAt
    }

    /// The moment its first picture was made, on the stream's clock, unless its playlist says better.
    public var zero: Double { createdAt.timeIntervalSince1970 - Self.head }

    /// Asks Twitch for the recording of the stream `login` is live with.
    public static func request(login: String) -> HTTPRequest {
        let query = "query RunningRecording($login: String!) { user(login: $login) { stream { archiveVideo { id createdAt status } } } }"
        let body = Request(operationName: "RunningRecording", variables: ["login": login], query: query)
        return Self.request((try? TwitchJSON.encoder.encode(body)) ?? Data())
    }

    /// Asks Twitch for the pass that opens the recording, which it refuses where the streamer keeps recordings for subscribers.
    public var passRequest: HTTPRequest { Self.request(GQLPlayback.vodRequestBody(vodID: id)) }

    private static func request(_ body: Data) -> HTTPRequest {
        HTTPRequest(
            method: .post,
            url: ChannelEventsGQL.endpoint,
            headers: ["Client-ID": GQLPlayback.webClientID, "Content-Type": "application/json"],
            body: body
        )
    }

    /// The recording's master playlist for the viewer `pass` was given to.
    public func master(pass: GQLPlayback.PlaybackAccessToken) -> URL {
        GQLPlayback.usherVODURL(id: id, token: pass.value, signature: pass.signature, clientID: GQLPlayback.webClientID)
    }

    /// Nil when the channel is offline or keeps no recording of this stream.
    public static func read(_ data: Data) throws -> RunningRecording? {
        let video = try TwitchJSON.decode(Response.self, from: data).data.user?.stream?.archiveVideo
        guard let video, video.status == nil || video.status == "RECORDING" else { return nil }
        return RunningRecording(id: video.id, createdAt: video.createdAt)
    }

    /// `playlist`, one of the recording's media playlists read from `url`, as AVPlayer needs it to play on the stream's
    /// clock: every address absolute, the first piece dated when Twitch left the dates out, and opened at `moment`.
    public func playlist(_ playlist: String, url: URL, opensAt moment: Double? = nil) -> String {
        let lines = LivePlaylistRewriter.absolute(
            playlist.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").filter { !$0.hasPrefix("#EXT-X-START") },
            base: url
        )
        guard let first = lines.firstIndex(where: { $0.hasPrefix("#EXTINF:") }) else { return lines.joined(separator: "\n") }
        let start = Self.start(of: lines[..<first]) ?? zero
        var out = Array(lines[..<first])
        if let moment {
            out.append("#EXT-X-START:TIME-OFFSET=" + String(format: "%.3f", max(0, moment - start)) + ",PRECISE=YES")
        }
        if Self.start(of: lines[..<first]) == nil {
            out.append("#EXT-X-PROGRAM-DATE-TIME:" + LivePlaylistRewriter.format(Date(timeIntervalSince1970: start)))
        }
        out += lines[first...]
        return out.joined(separator: "\n")
    }

    /// The moment `playlist`, one of the recording's media playlists, begins at: its own first date, or `zero` for one
    /// without dates. Nil for a text that lists nothing.
    public func start(of playlist: String) -> Double? {
        guard let first = playlist.range(of: "#EXTINF:") else { return nil }
        return Self.start(of: playlist[..<first.lowerBound].components(separatedBy: .newlines)[...]) ?? zero
    }

    private static func start(of lines: ArraySlice<String>) -> Double? {
        lines.last { $0.hasPrefix("#EXT-X-PROGRAM-DATE-TIME:") }
            .flatMap { LivePlaylistRewriter.date(String($0.dropFirst("#EXT-X-PROGRAM-DATE-TIME:".count)))?.timeIntervalSince1970 }
    }

    private struct Request: Encodable {
        let operationName: String
        let variables: [String: String]
        let query: String
    }

    private struct Response: Decodable {
        struct Payload: Decodable { let user: User? }
        struct User: Decodable { let stream: Stream? }
        struct Stream: Decodable { let archiveVideo: Video? }
        struct Video: Decodable {
            let id: String
            let createdAt: Date
            let status: String?
        }
        let data: Payload
    }
}
