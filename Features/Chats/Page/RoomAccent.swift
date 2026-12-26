import EmbrCore
import UIKit

/// The accent a styled chat gives everything written and pressed in it, carried down its views; nil leaves the app's.
struct RoomAccentTrait: UITraitDefinition {
    static let defaultValue: ChatStyle.Ink? = nil
    static let affectsColorAppearance = true
    static let name = "EmbrRoomAccent"
}

extension Theme {
    /// The accent of the chat a view stands in, and the app's own everywhere else.
    static var roomAccent: UIColor {
        let own = accent
        return UIColor { $0[RoomAccentTrait.self]?.uiColor ?? own.resolvedColor(with: $0) }
    }

    /// Text and symbols on a surface filled with `roomAccent`.
    static var onRoomAccent: UIColor {
        let own = onAccent
        return UIColor { traits in
            guard let accent = traits[RoomAccentTrait.self] else { return own }
            return accent.prefersDarkText ? .black : .white
        }
    }
}
