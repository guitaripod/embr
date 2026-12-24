import Foundation

/// A count with what it counts, in the form the number asks for: "1 viewer", "312 viewers", "41.2K viewers". A thousand and
/// more are written short and take the plural that every language has for thousands.
nonisolated enum Counted {
    static func viewers(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) viewers") : String(localized: "\(ShortNumber.text(count)) viewers")
    }

    static func watching(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) watching") : String(localized: "\(ShortNumber.text(count)) watching")
    }

    static func channels(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) channels") : String(localized: "\(ShortNumber.text(count)) channels")
    }

    static func followers(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) followers") : String(localized: "\(ShortNumber.text(count)) followers")
    }

    static func views(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) views") : String(localized: "\(ShortNumber.text(count)) views")
    }

    static func ratings(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) ratings") : String(localized: "\(ShortNumber.text(count)) ratings")
    }

    static func votes(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) votes") : String(localized: "\(ShortNumber.text(count)) votes")
    }

    static func voters(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) voters") : String(localized: "\(ShortNumber.text(count)) voters")
    }

    static func people(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) people") : String(localized: "\(ShortNumber.text(count)) people")
    }

    static func points(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) points") : String(localized: "\(ShortNumber.text(count)) points")
    }

    /// Points where a line has room for three letters.
    static func pts(_ count: Int) -> String {
        isWhole(count) ? String(localized: "\(count) pts") : String(localized: "\(ShortNumber.text(count)) pts")
    }

    private static func isWhole(_ count: Int) -> Bool { count < 1_000 }
}
