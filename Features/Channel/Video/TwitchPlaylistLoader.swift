import AVFoundation
import EmbrCore
import MidgarCore

/// Serves AVPlayer a live stream's Twitch playlists, read straight from Twitch and rewritten on the device by
/// `LivePlaylistRewriter`, so a live stream costs the worker nothing while it plays: the worker only resolves it. The
/// player asks for each playlist under the `embr-hls` scheme, which only this loader answers. A master comes back with
/// its variants under the same scheme, so every variant's reloads come here too; a media playlist comes back stripped
/// of ads with the segments as Twitch's own https URLs, which the player loads directly.
///
/// Every reload of a live playlist also goes on the page's tape, which is how the viewer can go back in it, and the
/// running recording of the stream plays through the same loader, opened at a moment on the stream's clock.
///
/// The rewriters' state (in Hyper, the first URI seen for each sequence number) lives here, one loader per player item,
/// and is touched only on `queue`, the queue the resource loader calls back on; that is what makes it safe to send.
nonisolated final class TwitchPlaylistLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    enum Reading: Sendable {
        case live(LiveLatency)
        case recording(RunningRecording, opensAt: Double)

        var name: String {
            switch self {
            case .live(let latency): latency.rawValue
            case .recording: "recording"
            }
        }
    }

    static let scheme = "embr-hls"

    let queue = DispatchQueue(label: "cc.midgarcorp.embr.twitch-playlist")
    private let reading: Reading
    private let deck: TapeDeck?
    private let session: URLSession
    private var rewriters: [URL: LivePlaylistRewriter] = [:]
    private let seeds: [URL: String]

    init(reading: Reading, deck: TapeDeck? = nil, seeds: [URL: String] = [:], session: URLSession = .shared) {
        self.reading = reading
        self.deck = deck
        self.seeds = seeds
        self.session = session
    }

    /// A player item that plays the Twitch playlist at `playlistURL` through a new loader, answering every request for it
    /// with `seed` when the caller has just read it: AVPlayer asks for a master twice, first for two bytes of it, and a
    /// second read of Twitch's would open another session with other addresses than the ones the page knows. The resource
    /// loader holds its delegate weakly, so the caller keeps the loader for as long as the item plays.
    static func item(playing playlistURL: URL, reading: Reading, deck: TapeDeck? = nil, seed: String? = nil) -> (item: AVPlayerItem, loader: TwitchPlaylistLoader) {
        let loader = TwitchPlaylistLoader(reading: reading, deck: deck, seeds: seed.map { [playlistURL: $0] } ?? [:])
        let asset = AVURLAsset(url: wrapped(playlistURL))
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return (AVPlayerItem(asset: asset), loader)
    }

    static func wrapped(_ url: URL) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "playlist"
        components.queryItems = [URLQueryItem(name: "u", value: url.absoluteString)]
        return components.url ?? url
    }

    static func unwrapped(_ url: URL) -> URL? {
        guard url.scheme == scheme,
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value,
              let upstream = URL(string: value), upstream.scheme == "https" else { return nil }
        return upstream
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url, let upstream = Self.unwrapped(url) else { return false }
        if let seed = seeds[upstream] {
            queue.async { self.answer(loadingRequest, upstream: upstream, data: Data(seed.utf8), status: 200, error: nil) }
            return true
        }
        var request = URLRequest(url: upstream, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.setValue("application/vnd.apple.mpegurl", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, response, error in
            guard let self else { return }
            let status = (response as? HTTPURLResponse)?.statusCode
            self.queue.async { self.answer(loadingRequest, upstream: upstream, data: data, status: status, error: error) }
        }.resume()
        return true
    }

    /// Hands the player the rewritten playlist, or the failure that makes the app's recovery reload the stream.
    private func answer(_ loadingRequest: AVAssetResourceLoadingRequest, upstream: URL, data: Data?, status: Int?, error: Error?) {
        guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
        guard status == 200, let data, let text = String(data: data, encoding: .utf8) else {
            MidgarLog.notice("HLS \(reading.name) playlist failed: status \(status.map(String.init) ?? "none") \(error?.localizedDescription ?? "")", category: .playback)
            loadingRequest.finishLoading(with: error ?? URLError(.badServerResponse))
            return
        }
        let body = Data(rewritten(text, upstream: upstream).utf8)
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(body.count)
            info.isByteRangeAccessSupported = false
        }
        loadingRequest.dataRequest?.respond(with: body)
        loadingRequest.finishLoading()
    }

    private func rewritten(_ text: String, upstream: URL) -> String {
        if LivePlaylistRewriter.isMaster(text) {
            return LivePlaylistRewriter.master(text, playlistURL: upstream, route: Self.wrapped)
        }
        switch reading {
        case .live(let latency):
            deck?.note(text, from: upstream)
            var rewriter = rewriters[upstream] ?? LivePlaylistRewriter(latency: latency)
            let out = rewriter.rewrite(text, playlistURL: upstream)
            rewriters[upstream] = rewriter
            return out
        case .recording(let recording, let moment):
            if let deck, deck.recordingStart == nil, let start = recording.start(of: text) { deck.noteRecording(startsAt: start) }
            return recording.playlist(text, url: upstream, opensAt: moment)
        }
    }
}
