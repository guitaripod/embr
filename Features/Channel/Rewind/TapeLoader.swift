import AVFoundation
import EmbrCore
import MidgarCore

/// Plays the last minutes of a live stream. AVPlayer asks it for one playlist again and again, as it does for a live one;
/// each time it reads Twitch's playlist, which lists 28 seconds, adds what is new to the tape and answers with the tape,
/// which lists four and a half minutes. The pieces themselves AVPlayer fetches from Twitch.
///
/// Everything here is touched only on `queue`, the queue the resource loader calls back on.
nonisolated final class TapeLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let scheme = "embr-tape"
    /// A tape read this recently opens at once, before it is read again.
    private static let fresh: TimeInterval = 4

    private let queue = DispatchQueue(label: "cc.midgarcorp.embr.tape")
    private let deck: TapeDeck
    private let opensAt: Double
    private var hasAnswered = false
    private var misses = 0

    private init(deck: TapeDeck, opensAt: Double) {
        self.deck = deck
        self.opensAt = opensAt
    }

    /// An item that plays the tape from `moment`. The resource loader holds its delegate weakly, so the caller keeps the
    /// loader for as long as the item plays.
    static func item(playing deck: TapeDeck, from moment: Double) -> (item: AVPlayerItem, loader: TapeLoader) {
        let loader = TapeLoader(deck: deck, opensAt: moment)
        let asset = AVURLAsset(url: URL(string: "\(scheme)://tape/\(UUID().uuidString).m3u8")!)
        asset.resourceLoader.setDelegate(loader, queue: loader.queue)
        return (AVPlayerItem(asset: asset), loader)
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard loadingRequest.request.url?.scheme == Self.scheme else { return false }
        if !hasAnswered, deck.age < Self.fresh {
            queue.async { self.answer(loadingRequest) }
            return true
        }
        deck.read { [weak self] answered in
            guard let self else { return }
            self.queue.async {
                self.note(answered)
                self.answer(loadingRequest)
            }
        }
        return true
    }

    private func note(_ answered: Bool) {
        misses = answered ? 0 : misses + 1
        guard misses == 3 else { return }
        MidgarLog.notice("HLS tape: Twitch's playlist did not answer \(misses) times in a row", category: .playback)
    }

    private func answer(_ loadingRequest: AVAssetResourceLoadingRequest) {
        guard !loadingRequest.isCancelled, !loadingRequest.isFinished else { return }
        guard let text = deck.playlist(opensAt: opensAt) else { return loadingRequest.finishLoading(with: URLError(.resourceUnavailable)) }
        hasAnswered = true
        let body = Data(text.utf8)
        if let info = loadingRequest.contentInformationRequest {
            info.contentType = "public.m3u-playlist"
            info.contentLength = Int64(body.count)
            info.isByteRangeAccessSupported = false
        }
        loadingRequest.dataRequest?.respond(with: body)
        loadingRequest.finishLoading()
    }
}
