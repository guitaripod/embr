import Foundation

/// How long ago something was, as short as the viewer's language writes it in words. The system's shortest form is a
/// negative number in some of them ("-1 j" in French, "−2 h" in Swedish) and a lone letter in others ("vor 3 m" in German,
/// "5 g. temu" in Polish), and those get the next longer one. It is short enough to stay on one line whole.
@MainActor
enum TimeAgo {
    private static let counting = formatter(.numeric)
    private static let naming = formatter(.named)

    /// "3 hr. ago", a number whatever the time.
    static func counted(_ date: Date, now: Date = Date()) -> String {
        counting.localizedString(for: date, relativeTo: now).unbroken
    }

    /// "yesterday" and "now" where the language has a word for it, a number otherwise.
    static func named(_ date: Date, now: Date = Date()) -> String {
        naming.localizedString(for: date, relativeTo: now).unbroken
    }

    /// Kept for the life of the app by whoever asks: building one costs more than writing a date with it.
    static func formatter(_ style: RelativeDateTimeFormatter.DateTimeStyle, locale: Locale = .autoupdatingCurrent) -> RelativeDateTimeFormatter {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.dateTimeStyle = style
        formatter.unitsStyle = .abbreviated
        let threeHours = formatter.localizedString(fromTimeInterval: -3 * 3_600)
        let isTooShort = ["de", "pl"].contains(locale.language.languageCode?.identifier) || ["-", "−", "–"].contains(where: threeHours.hasPrefix)
        if isTooShort { formatter.unitsStyle = .short }
        return formatter
    }
}
