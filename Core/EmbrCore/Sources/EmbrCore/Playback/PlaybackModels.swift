import Foundation

public struct PlaybackResolution: Sendable, Equatable {
    /// The master playlist to play.
    public let masterPlaylistURL: URL
    public let qualities: [StreamQuality]
    public let expiresAt: Date?
    /// The session's master in each latency mode: the standard one always, the Hyper one only when the worker handed
    /// it to a Founding Member.
    public let standardPlaylistURL: URL
    public let hyperPlaylistURL: URL?

    public init(masterPlaylistURL: URL, qualities: [StreamQuality] = [], expiresAt: Date? = nil, hyperPlaylistURL: URL? = nil) {
        self.masterPlaylistURL = masterPlaylistURL
        self.qualities = qualities
        self.expiresAt = expiresAt
        self.standardPlaylistURL = masterPlaylistURL
        self.hyperPlaylistURL = hyperPlaylistURL
    }

    private init(playing: URL, standard: URL, hyper: URL?, qualities: [StreamQuality], expiresAt: Date?) {
        self.masterPlaylistURL = playing
        self.qualities = qualities
        self.expiresAt = expiresAt
        self.standardPlaylistURL = standard
        self.hyperPlaylistURL = hyper
    }

    /// Whether this session can play in Hyper Low Latency.
    public var offersHyper: Bool { hyperPlaylistURL != nil }

    /// Twitch's own master for the session: the `src` the worker's proxy link carries, which Hyper reads directly so
    /// the worker serves none of its playlists.
    public var upstreamMasterURL: URL? {
        guard let source = URLComponents(url: standardPlaylistURL, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "src" })?.value,
              let url = URL(string: source), url.scheme == "https" else { return nil }
        return url
    }

    /// The latency mode the playing master is in.
    public var latency: LiveLatency {
        hyperPlaylistURL != nil && masterPlaylistURL == hyperPlaylistURL ? .hyper : .standard
    }

    /// The same Twitch session in another latency mode, so a switch brings no fresh preroll; standard when the
    /// session offers no Hyper link.
    public func withLatency(_ latency: LiveLatency) -> PlaybackResolution {
        let playing = latency == .hyper ? (hyperPlaylistURL ?? standardPlaylistURL) : standardPlaylistURL
        return PlaybackResolution(playing: playing, standard: standardPlaylistURL, hyper: hyperPlaylistURL, qualities: qualities, expiresAt: expiresAt)
    }
}

public struct StreamQuality: Sendable, Equatable, Hashable, Identifiable {
    public let name: String
    public let url: URL
    public let bandwidth: Int?
    public let resolution: String?
    public let frameRate: Double?
    public let isAudioOnly: Bool

    public var id: String { name }

    public init(name: String, url: URL, bandwidth: Int? = nil, resolution: String? = nil, frameRate: Double? = nil, isAudioOnly: Bool = false) {
        self.name = name
        self.url = url
        self.bandwidth = bandwidth
        self.resolution = resolution
        self.frameRate = frameRate
        self.isAudioOnly = isAudioOnly
    }
}

extension StreamQuality {
    /// The same quality in another list of the same stream. Twitch names them otherwise live than in the recording it
    /// writes: "1080p60 (source)" and "1080p60", "480p30" and "480p", "audio_only" and "Audio Only". Where the other list
    /// lacks it, the best one that takes no more data, or else the smallest.
    public func counterpart(in others: [StreamQuality]) -> StreamQuality? {
        if isAudioOnly, let sound = others.first(where: \.isAudioOnly) { return sound }
        let pictures = others.filter { !$0.isAudioOnly }
        let twin = pictures.first { $0.name == name } ?? pictures.first {
            resolution != nil && $0.resolution == resolution && abs(($0.frameRate ?? 30) - (frameRate ?? 30)) < 2
        }
        let size = { (quality: StreamQuality) in quality.bandwidth ?? 0 }
        return twin ?? pictures.filter { size($0) <= size(self) }.max { size($0) < size($1) } ?? pictures.min { size($0) < size($1) }
    }
}

public struct HLSVariant: Sendable, Equatable {
    public let url: String
    public let bandwidth: Int?
    public let resolution: String?
    public let frameRate: Double?
    public let videoName: String?
    public let groupID: String?

    public init(url: String, bandwidth: Int?, resolution: String?, frameRate: Double?, videoName: String?, groupID: String?) {
        self.url = url
        self.bandwidth = bandwidth
        self.resolution = resolution
        self.frameRate = frameRate
        self.videoName = videoName
        self.groupID = groupID
    }
}

public struct HLSSegment: Sendable, Equatable {
    public let uri: String
    public let duration: Double
    public let isPrefetch: Bool
    public let attachedTags: [String]

    public init(uri: String, duration: Double, isPrefetch: Bool, attachedTags: [String]) {
        self.uri = uri
        self.duration = duration
        self.isPrefetch = isPrefetch
        self.attachedTags = attachedTags
    }
}
