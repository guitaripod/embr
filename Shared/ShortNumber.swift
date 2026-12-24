import Foundation

/// A count in the fewest letters that still say how many: "41.2K" as every Twitch chat writes it, and "4.1万" in the
/// languages that count in ten thousands, which get the whole number below that.
nonisolated enum ShortNumber {
    static func text(_ count: Int, locale: Locale = .autoupdatingCurrent) -> String {
        if ["ja", "ko", "zh"].contains(locale.language.languageCode?.identifier) {
            guard count >= 10_000 else { return count.formatted(.number.locale(locale)) }
            return count.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(locale))
        }
        if count >= 999_950 { return String(format: "%.1fM", locale: locale, Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", locale: locale, Double(count) / 1_000) }
        return String(count)
    }

    /// "56%", with the space some languages set before the sign: "56 %" in German, French and the Nordic ones.
    static func percent(_ whole: Int, locale: Locale = .autoupdatingCurrent) -> String {
        whole.formatted(.percent.locale(locale))
    }
}
