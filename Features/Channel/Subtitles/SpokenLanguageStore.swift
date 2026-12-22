import Foundation

/// Remembers the channels whose language the viewer corrected, since Twitch's label is what the streamer once picked.
/// Kept by channel login, the ones watched longest ago leaving first.
@MainActor
final class SpokenLanguageStore {
    static let shared = SpokenLanguageStore()

    private static let key = "embr.listening.channels"
    private static let limit = 200
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func language(of channel: String) -> String? {
        entries.first { $0.channel == channel }?.language
    }

    /// Keeps the language for the channel, or forgets it again with nil.
    func set(_ language: String?, for channel: String) {
        var kept = entries.filter { $0.channel != channel }
        if let language { kept.insert((channel, language), at: 0) }
        defaults.set(kept.prefix(Self.limit).map { [$0.channel, $0.language] }, forKey: Self.key)
    }

    private var entries: [(channel: String, language: String)] {
        (defaults.array(forKey: Self.key) as? [[String]] ?? []).compactMap { $0.count == 2 ? ($0[0], $0[1]) : nil }
    }
}
