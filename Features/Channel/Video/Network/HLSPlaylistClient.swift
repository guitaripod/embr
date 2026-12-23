import Foundation

/// Fetches the text of an HLS playlist.
nonisolated struct HLSPlaylistClient: Sendable {
    var session = URLSession.shared

    /// The playlist at `url`, or nil when it does not answer 200 within `timeout` seconds.
    func playlist(at url: URL, timeout: TimeInterval = 8) async -> String? {
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
