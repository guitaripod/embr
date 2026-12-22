import EmbrCore
import Foundation
import os

/// The addresses of the last minutes of a live stream's sound-only track, so listening can begin with what was said
/// before anyone asked for it: Twitch lists 28 seconds and serves four and a half minutes. Whatever reads the track's
/// playlist writes to it, on queues of their own, so one lock guards everything here.
nonisolated final class SoundTape: Sendable {
    private struct State {
        var tape = LiveTape()
        var url: URL?
        var readAt = Date.distantPast
        var lost = Set<URL>()
    }

    private static let quality = "sound"
    /// Twitch lists 28 seconds, so reading this often misses nothing.
    private static let readEvery: TimeInterval = 14
    private static let timeout: TimeInterval = 5

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    /// The playlist of the track in the session the page plays; nil until its master was read.
    var url: URL? { state.withLock { $0.url } }

    /// Goes over to the track of another session of the same stream. What it holds already stays good.
    func follow(_ url: URL?) {
        state.withLock { $0.url = url }
    }

    /// Takes in a reload of the track's playlist, as Twitch sent it.
    func note(_ text: String, from url: URL) {
        var rewriter = LivePlaylistRewriter(latency: .standard)
        guard let playlist = DatedPlaylist(rewriter.rewrite(text, playlistURL: url), url: url) else { return }
        state.withLock { state in
            state.tape.note(playlist, quality: Self.quality, now: Date().timeIntervalSince1970)
            state.lost.formIntersection(state.tape.pieces.map(\.segment.url))
            state.readAt = Date()
        }
    }

    /// The first piece that holds something from `moment` on.
    func piece(from moment: Double) -> DatedPlaylist.Segment? {
        state.withLock { state in
            state.tape.pieces.first { $0.segment.end > moment + ListenedStretches.seam && !state.lost.contains($0.segment.url) }?.segment
        }
    }

    /// Whether what was said at `moment` can be listened to.
    func holds(_ moment: Double) -> Bool {
        piece(from: moment).map { $0.start <= moment + ListenedStretches.seam } ?? false
    }

    /// Notes a piece Twitch did not give.
    func lose(_ piece: DatedPlaylist.Segment) {
        state.withLock { _ = $0.lost.insert(piece.url) }
    }

    /// Reads the playlist once more when it is about to lose something nobody has read.
    func keep() {
        let due: URL? = state.withLock { state in
            guard let url = state.url, Date().timeIntervalSince(state.readAt) > Self.readEvery else { return nil }
            state.readAt = Date()
            return url
        }
        guard let due else { return }
        let request = URLRequest(url: due, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: Self.timeout)
        session.dataTask(with: request) { [weak self] data, response, _ in
            guard let self, (response as? HTTPURLResponse)?.statusCode == 200, let data, let text = String(data: data, encoding: .utf8) else { return }
            self.note(text, from: due)
        }.resume()
    }
}
