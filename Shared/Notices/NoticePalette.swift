import UIKit

/// The one set of colors everything that notifies the viewer uses: counts on tabs, rows and buttons, Activity's cards,
/// chat's status bar and channel notices, the polls card, the player's messages and Studio's status. Soft pastels in dark
/// mode and the same hues deepened in light mode, each at least 4.5:1 against every page and its own tinted card. A count
/// wears the viewer's accent, and red stays with what is live and with buttons that destroy something.
enum NoticePalette {
    /// Something went well, arrived or was given: a connection, a subscription, a game coming out.
    static let good = Tone(light: 0x13623F, dark: 0x86E0B8)
    /// News from elsewhere: a raid.
    static let news = Tone(light: 0x1F5B8F, dark: 0x93CBFF)
    /// A prize or a cheer: a bits badge, a poll's winner.
    static let prize = Tone(light: 0x755200, dark: 0xF7D27A)
    /// Wait or take care: reconnecting, slow mode, Twitch having trouble.
    static let caution = Tone(light: 0x87450A, dark: 0xFFC08A)
    /// Something failed, was called off or is about to run out.
    static let problem = Tone(light: 0xA0352F, dark: 0xFF9F94)

    /// Every tone, for the test that measures them against the pages.
    static let tones = [good, news, prize, caution, problem]

    /// Behind a count, in the viewer's accent as it is when the count is drawn.
    static var count: UIColor { Theme.accent }
    /// A count's digits.
    static var onCount: UIColor { Theme.onAccent }

    /// Behind a white symbol that stands for notifications: always violet, since white is lost on the pale accents.
    static let tile = SupporterAccent.violet.color

    struct Tone: Sendable {
        /// Follows the appearance it is drawn in.
        let color: UIColor
        /// The dark mode color wherever it is drawn, for what lies over video and in Studio's dark room.
        let onDark: UIColor
        /// The tint of a card this tone's text stands on: a wash of the pastel in both appearances, since the deep color
        /// thinned out over a white page turns muddy.
        let card: UIColor

        init(light: UInt32, dark: UInt32) {
            let deep = Self.rgb(light)
            let soft = Self.rgb(dark)
            onDark = soft
            color = UIColor { $0.userInterfaceStyle == .dark ? soft : deep }
            card = UIColor { soft.withAlphaComponent($0.userInterfaceStyle == .dark ? 0.13 : 0.34) }
        }

        private static func rgb(_ hex: UInt32) -> UIColor {
            UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

#if os(iOS)
extension NoticePalette {
    /// A count on a navigation bar button, or nothing at zero.
    @available(iOS 26.0, *)
    @MainActor static func barBadge(_ count: Int) -> UIBarButtonItem.Badge? {
        guard count > 0 else { return nil }
        var badge = UIBarButtonItem.Badge.count(count)
        badge.backgroundColor = Self.count
        badge.foregroundColor = onCount
        return badge
    }
}
#endif
