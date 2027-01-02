import EmbrCore
import Foundation
import os

/// Holds the tape of the page's live stream. Whatever reads the stream's playlist writes to it: the loader that feeds the
/// live picture, the one that feeds the picture further back, or the deck itself while neither plays. They run on queues
/// of their own, so one lock guards everything here. The stream's sound-only track has a tape of its own beside it.
nonisolated final class TapeDeck: Sendable {
    private struct Followed {
        var url: URL
        var quality: String
    }

    private struct State {
        var tape = LiveTape()
        var names: [URL: String] = [:]
        var bandwidths: [String: Int] = [:]
        var isPlaying = false
        var formerNames: [URL: String] = [:]
        var followed: Followed?
        var readAt = Date.distantPast
        /// When any of the stream's playlists last told whether it goes on, the sound-only one too.
        var toldAt = Date.distantPast
        var isClosed = false
        var recordingStart: Double?
    }

    /// How long after a reload its playlist still tells whether the stream goes on.
    private static let fresh: TimeInterval = 20

    let sounds: SoundTape
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
        sounds = SoundTape(session: session)
    }

    var stretch: ClosedRange<Double>? { state.withLock { $0.tape.stretch } }
    var quality: String? { state.withLock { $0.tape.quality } }
    /// How long ago the stream's playlist was last read.
    var age: TimeInterval { Date().timeIntervalSince(state.withLock { $0.readAt }) }
    /// Whether one of the stream's playlists was read moments ago and Twitch had not closed it.
    var isGoingOn: Bool { state.withLock { !$0.isClosed && Date().timeIntervalSince($0.toldAt) < Self.fresh } }
    /// When the running recording begins, by its own dates.
    var recordingStart: Double? { state.withLock { $0.recordingStart } }

    /// How long the longest of the newest pieces is, in seconds.
    var longestPiece: TimeInterval? { state.withLock { $0.tape.pieces.suffix(7).map(\.segment.duration).max() } }

    /// Whether an item plays the tape, whose pieces then keep their addresses.
    func setPlaying(_ playing: Bool) {
        state.withLock { $0.isPlaying = playing }
    }

    func playlist(opensAt moment: Double?) -> String? {
        state.withLock { $0.tape.pieces.isEmpty ? nil : $0.tape.playlist(opensAt: moment) }
    }

    /// The addresses the stream's qualities have in this session. The ones of the session before still count, for reloads
    /// that are under way. The sound-only track is left out, so what a listener's player reads never gets on the tape:
    /// AVPlayer stands still when it goes back over a seam between sound alone and pictures.
    func learn(_ qualities: [StreamQuality]) {
        sounds.follow(qualities.first { $0.isAudioOnly && $0.url.host?.hasSuffix(".ttvnw.net") == true }?.url)
        let pictures = qualities.filter { !$0.isAudioOnly }
        guard !pictures.isEmpty else { return }
        state.withLock { state in
            let names = Dictionary(pictures.map { ($0.url, $0.name) }) { first, _ in first }
            guard names != state.names else { return }
            state.formerNames = state.names
            state.names = names
            state.bandwidths = Dictionary(pictures.map { ($0.name, $0.bandwidth ?? 0) }) { first, _ in first }
            if let followed = state.followed, let renewed = pictures.first(where: { $0.name == followed.quality }) {
                state.followed = Followed(url: renewed.url, quality: renewed.name)
            }
        }
    }

    /// Reads on in `quality`, which the viewer picked.
    func follow(_ quality: StreamQuality) {
        state.withLock { state in
            state.followed = Followed(url: quality.url, quality: quality.name)
            state.tape.follow(quality.name)
        }
    }

    /// Takes in a reload of the live playlist at `url`, as Twitch sent it.
    func note(_ text: String, from url: URL) {
        var rewriter = LivePlaylistRewriter(latency: .standard)
        guard let playlist = DatedPlaylist(rewriter.rewrite(text, playlistURL: url), url: url) else { return }
        state.withLock { state in
            state.isClosed = !playlist.isGrowing
            state.toldAt = Date()
            guard let quality = state.names[url] ?? state.formerNames[url] else { return }
            let isBetter = state.bandwidths[quality] ?? 0 > state.tape.quality.flatMap { state.bandwidths[$0] } ?? 0
            state.tape.note(playlist, quality: quality, now: Date().timeIntervalSince1970, replacing: isBetter && !state.isPlaying)
            guard state.tape.quality ?? quality == quality else { return }
            state.readAt = Date()
            if state.names[url] != nil { state.followed = Followed(url: url, quality: quality) }
        }
    }

    func noteRecording(startsAt start: Double) {
        state.withLock { $0.recordingStart = start }
    }

    func forgetRecording() {
        state.withLock { $0.recordingStart = nil }
    }

    /// Reads the playlist the tape follows once and says whether Twitch answered.
    func read(timeout: TimeInterval = 5, completion: @escaping @Sendable (Bool) -> Void = { _ in }) {
        guard let url = state.withLock({ $0.followed?.url }) else { return completion(false) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self, (response as? HTTPURLResponse)?.statusCode == 200, let data, let text = String(data: data, encoding: .utf8) else {
                return completion(false)
            }
            self.note(text, from: url)
            completion(true)
        }.resume()
    }
}
