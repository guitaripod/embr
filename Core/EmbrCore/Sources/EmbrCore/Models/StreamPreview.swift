import Foundation

/// The picture Twitch draws of a live stream. Its address names only the channel and the size, and Twitch redraws what
/// is behind it every few minutes, so an image cache keyed by the address alone keeps showing the first picture it saw.
public enum StreamPreview {
    /// How long a preview stands before a list asks for it again, about the pace Twitch redraws them at.
    public static let lifetime: TimeInterval = 300

    public static func isPreview(_ url: URL) -> Bool {
        url.path.hasPrefix("/previews-ttv/")
    }

    /// The key an image cache keeps `url` under: the address, and for a preview the `lifetime` it was asked for in, so a
    /// picture from an earlier one is never taken for the current one.
    public static func cacheKey(for url: URL, now: Date = Date()) -> String {
        guard isPreview(url) else { return url.absoluteString }
        let period = Int((now.timeIntervalSinceReferenceDate / lifetime).rounded(.down))
        return url.absoluteString + "#" + String(period)
    }
}
