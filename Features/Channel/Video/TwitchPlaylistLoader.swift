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
/// Where the page can write subtitles, a master also offers them as captions the player draws by itself, for picture in
/// picture. They come from the page's `CaptionFeed` and are read only while the player has been told to show them.
///
/// A session of Twitch's lasts about twenty minutes. Before it runs out the page hands over the next one's addresses
/// (`carryOver(to:)`) and the item plays on: every reload tries the new session first and is answered from the old one
/// until `SessionHandover` can join the two without the player noticing.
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

        var isRecording: Bool {
            if case .recording = self { true } else { false }
        }
    }

    static let scheme = "embr-hls"
    private static let captionsAddress = URL(string: "\(scheme)://captions")!

    let queue = DispatchQueue(label: "cc.midgarcorp.embr.twitch-playlist")
    private let reading: Reading
    private let deck: TapeDeck?
    private let session: URLSession
    private var rewriters: [URL: LivePlaylistRewriter] = [:]
    private let seeds: [URL: String]
    private let captions: CaptionFeed?
    private let stamps: StampReader
    /// The media playlist the player was given last, which is of the variant it plays.
    private var newest: (text: String, url: URL)?
    /// Each variant under the address the player knows it by, over every session it was read in.
    private var handovers: [URL: SessionHandover] = [:]
    /// Where a variant is read now, once that is no longer the address the player knows it by.
    private var sources: [URL: URL] = [:]
    /// Where each variant is in the session that is to take over, until it has.
    private var successors: [URL: URL] = [:]

    init(reading: Reading, deck: TapeDeck? = nil, captions: CaptionFeed? = nil, seeds: [URL: String] = [:], session: URLSession = .shared) {
        self.reading = reading
        self.deck = deck
        self.captions = captions
        self.seeds = seeds
        self.session = session
        stamps = StampReader(session: session)
    }

    /// A player item that plays the Twitch playlist at `playlistURL` through a new loader, answering every request for it
    /// with `seed` when the caller has just read it: AVPlayer asks for a master twice, first for two bytes of it, and a
    /// second read of Twitch's would open another session with other addresses than the ones the page knows. The resource
    /// loader holds its delegate weakly, so the caller keeps the loader for as long as the item plays.
    static func item(
        playing playlistURL: URL, reading: Reading, deck: TapeDeck? = nil, captions: CaptionFeed? = nil, seed: String? = nil
    ) -> (item: AVPlayerItem, loader: TwitchPlaylistLoader) {
        let loader = TwitchPlaylistLoader(reading: reading, deck: deck, captions: captions, seeds: seed.map { [playlistURL: $0] } ?? [:])
        let asset = AVURLAsset(url: wrapped(playlistURL))
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return (AVPlayerItem(asset: asset), loader)
    }

    /// `url` under the scheme this loader answers. It ends as a playlist's address does because an Apple TV asks for
    /// nothing else: given addresses without a file's name it took the master and then never asked for a variant of it
    /// (tvOS 18.6, 2027-01-02).
    static func wrapped(_ url: URL) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "playlist"
        components.path = "/live.m3u8"
        components.queryItems = [URLQueryItem(name: "u", value: url.absoluteString)]
        return components.url ?? url
    }

    static func unwrapped(_ url: URL) -> URL? {
        guard url.scheme == scheme,
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value,
              let upstream = URL(string: value), upstream.scheme == "https" else { return nil }
        return upstream
    }

    /// Has the item play on in another session of the same stream, whose variants are at `addresses`, told by the address
    /// the player knows each one by.
    func carryOver(to addresses: [URL: URL]) {
        queue.async { self.successors = addresses }
    }

    /// Whether what the player reads comes from the session handed over last.
    func hasCarriedOver() async -> Bool {
        await withCheckedContinuation { done in queue.async { done.resume(returning: self.successors.isEmpty) } }
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let url = loadingRequest.request.url else { return false }
        if url == Self.captionsAddress {
            queue.async { self.answerCaptions(loadingRequest) }
            return true
        }
        guard let upstream = Self.unwrapped(url) else { return false }
        if let seed = seeds[upstream] {
            queue.async { self.answer(loadingRequest, upstream: upstream, data: Data(seed.utf8), status: 200, error: nil) }
            return true
        }
        queue.async { self.reload(upstream, for: loadingRequest) }
        return true
    }

    /// Answers a reload of the playlist the player knows as `known`: from the session that is to take over as soon as that
    /// can be joined, until then from the one it has been reading.
    private func reload(_ known: URL, for loadingRequest: AVAssetResourceLoadingRequest) {
        guard let successor = successors[known], handovers[known]?.hasBegun == true else { return reloadAsBefore(known, for: loadingRequest) }
        read(successor, timeout: Self.trialTimeout) { data, status, _ in
            guard status == 200, let text = data.flatMap({ String(data: $0, encoding: .utf8) }), self.successors[known] == successor,
                  let joined = self.join(text, from: successor, as: known) else { return self.reloadAsBefore(known, for: loadingRequest) }
            self.newest = (joined, successor)
            self.give(joined, to: loadingRequest)
        }
    }

    private func reloadAsBefore(_ known: URL, for loadingRequest: AVAssetResourceLoadingRequest) {
        let source = sources[known] ?? known
        read(source, timeout: Self.timeout) { data, status, error in
            guard source == self.sources[known] ?? known else { return self.reloadAsBefore(known, for: loadingRequest) }
            self.answer(loadingRequest, upstream: known, data: data, status: status, error: error)
        }
    }

    /// The next session's playlist as the player can take it in place of this one's, or nil while it cannot. Once it can,
    /// every variant is read there.
    private func join(_ text: String, from successor: URL, as known: URL) -> String? {
        guard case .live(let latency) = reading, !LivePlaylistRewriter.isMaster(text) else { return nil }
        var rewriter = rewriters[successor] ?? LivePlaylistRewriter(latency: latency)
        let out = rewriter.rewrite(text, playlistURL: successor)
        rewriters[successor] = rewriter
        guard let joined = handovers[known, default: SessionHandover()].join(out), let shift = handovers[known]?.shift else { return nil }
        for (url, next) in successors {
            rewriters[sources[url] ?? url] = nil
            sources[url] = next
            handovers[url, default: SessionHandover()].move(by: shift)
        }
        successors = [:]
        deck?.note(text, from: successor)
        MidgarLog.info("HLS plays on in the next session, its numbers \(shift) apart", category: .playback)
        return joined
    }

    private static let timeout: TimeInterval = 8
    /// A new session that answers slowly does not keep the player from what the old one has.
    private static let trialTimeout: TimeInterval = 3

    /// Reads a playlist and comes back on `queue`.
    private func read(_ url: URL, timeout: TimeInterval, then done: @escaping @Sendable (Data?, Int?, Error?) -> Void) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/vnd.apple.mpegurl", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            self?.queue.async { done(data, status, error) }
        }.resume()
    }

    /// Hands the player the rewritten playlist, or the failure that makes the app's recovery reload the stream.
    private func answer(_ loadingRequest: AVAssetResourceLoadingRequest, upstream: URL, data: Data?, status: Int?, error: Error?) {
        guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
        guard status == 200, let data, let text = String(data: data, encoding: .utf8) else {
            MidgarLog.notice("HLS \(reading.name) playlist failed: status \(status.map(String.init) ?? "none") \(error?.localizedDescription ?? "")", category: .playback)
            loadingRequest.finishLoading(with: error ?? URLError(.badServerResponse))
            return
        }
        give(rewritten(text, upstream: upstream), to: loadingRequest)
    }

    /// Answers with what the page has written so far, tied to the picture by the clock of the pieces it plays.
    private func answerCaptions(_ loadingRequest: AVAssetResourceLoadingRequest) {
        guard let captions else { return give(CaptionTrack.nothing, to: loadingRequest) }
        let newest = newest
        Task { [self] in
            let tie = await stamps.tie
            queue.async { self.give(tie.map(captions.playlist) ?? CaptionTrack.nothing, to: loadingRequest) }
            if let newest { await stamps.read(in: newest.text, from: newest.url) }
        }
    }

    /// Reads what captions need before the player may be told to show them. False while nothing has been played yet or it
    /// could not be read.
    func readyCaptions() async -> Bool {
        guard captions != nil else { return false }
        if let newest = await withCheckedContinuation({ done in queue.async { done.resume(returning: self.newest) } }) {
            await stamps.read(in: newest.text, from: newest.url)
        }
        return await stamps.tie != nil
    }

    private func give(_ playlist: String, to loadingRequest: AVAssetResourceLoadingRequest) {
        guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
        let body = Data(playlist.utf8)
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
            let master = reading.isRecording ? LivePlaylistRewriter.picturesOnly(text) : text
            return LivePlaylistRewriter.master(master, playlistURL: upstream, captions: captions == nil ? nil : Self.captionsAddress, route: Self.wrapped)
        }
        let out = media(text, upstream: upstream)
        newest = (out, upstream)
        return out
    }

    /// A reload of the variant the player knows as `upstream`, wherever that is read now.
    private func media(_ text: String, upstream: URL) -> String {
        switch reading {
        case .live(let latency):
            let source = sources[upstream] ?? upstream
            deck?.note(text, from: source)
            var rewriter = rewriters[source] ?? LivePlaylistRewriter(latency: latency)
            let out = rewriter.rewrite(text, playlistURL: source)
            rewriters[source] = rewriter
            guard source == upstream else { return handovers[upstream, default: SessionHandover()].follow(out) }
            handovers[upstream, default: SessionHandover()].note(out)
            return out
        case .recording(let recording, let moment):
            if let deck, deck.recordingStart == nil, let start = recording.start(of: text) { deck.noteRecording(startsAt: start) }
            return recording.playlist(text, url: upstream, opensAt: moment)
        }
    }
}
