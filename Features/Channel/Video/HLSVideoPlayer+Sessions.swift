import EmbrCore
import Foundation
import MidgarCore

/// Going over from one Twitch session to the next while the stream plays. A session runs out after about twenty minutes,
/// and loading the stream again for a new one stops the picture, on a TV for seconds, and may begin with an ad.
extension HLSVideoPlayer {
    /// How long the new session has to get through an ad it began with and to list what the player needs.
    private static let handoverPatience: TimeInterval = 90

    /// Whether what plays could go over to another session as it is. That the stream goes on is asked of its playlists and
    /// not of the item, which on a TV knows only what the TV answers.
    var canCarryOver: Bool {
        readsTwitchDirectly && (playsDirect || pinsVariant) && playlistLoader != nil && !isBehind
            && currentItem?.status == .readyToPlay && isStreamGoingOn
    }

    /// Has what plays go on in the session of `resolution`, and says whether it does. A viewer who goes back in the stream
    /// meanwhile takes the session over there.
    func carryOver(to resolution: PlaybackResolution) async -> Bool {
        guard let upstream = resolution.upstreamMasterURL, let text = await master(at: upstream), !Task.isCancelled else { return false }
        let qualities = HLSPlaylistParser.qualities(text), generation = loadGeneration
        let deadline = Date().addingTimeInterval(Self.handoverPatience)
        var told: TwitchPlaylistLoader?
        while Date() < deadline, loadGeneration == generation, !Task.isCancelled {
            guard !isBehind else {
                renew(with: resolution)
                return true
            }
            guard let loader = playlistLoader, let addresses = addresses(in: qualities) else { break }
            if told !== loader {
                loader.carryOver(to: addresses)
                told = loader
            } else if await loader.hasCarriedOver(), loader === playlistLoader, loadGeneration == generation, !isBehind {
                takeOver(resolution, qualities: qualities, master: (upstream, text))
                return true
            }
            try? await Task.sleep(for: .seconds(1))
        }
        told?.carryOver(to: [:])
        MidgarLog.notice("HLS could not play on in the next session", category: .playback)
        return false
    }

    /// Where the new session has each variant the item knows, or nil when it lacks one.
    private func addresses(in qualities: [StreamQuality]) -> [URL: URL]? {
        let new = Dictionary(qualities.map { ($0.name, $0.url) }) { first, _ in first }
        var addresses: [URL: URL] = [:]
        for (name, url) in knownVariants {
            guard let next = new[name] else { return nil }
            addresses[url] = next
        }
        return addresses.isEmpty ? nil : addresses
    }

    private func takeOver(_ resolution: PlaybackResolution, qualities: [StreamQuality], master: (url: URL, text: String)) {
        self.resolution = resolution
        adopt(qualities)
        directMaster = pinsVariant ? nil : master
        pinnedQuality = pinnedAmongQualities
    }

    /// Twitch's master of a session, read once: every read opens another session, with addresses of its own and perhaps an
    /// ad at its start.
    func master(at upstream: URL) async -> String? {
        if let known = masters.last(where: { $0.url == upstream }) { return known.text }
        guard let text = await HLSPlaylistClient().playlist(at: upstream), !HLSPlaylistParser.qualities(text).isEmpty else { return nil }
        masters = masters.suffix(1) + [(upstream, text)]
        return text
    }
}
