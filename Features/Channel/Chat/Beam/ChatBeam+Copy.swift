import EmbrCore
import Foundation

extension ChatBeam {
    /// The beam's name: its preset's, or Custom once something was changed by hand.
    var title: String {
        guard let template else { return String(localized: "Custom") }
        return Self.title(ofTemplate: template)
    }

    static func title(ofTemplate id: String) -> String {
        switch id {
        case "standard": String(localized: "Standard")
        case "campfire": String(localized: "Campfire")
        case "northern-lights": String(localized: "Northern Lights")
        case "storm": String(localized: "Storm")
        case "lagoon": String(localized: "Lagoon")
        case "prism": String(localized: "Prism")
        case "neon-run": String(localized: "Neon Run")
        case "sakura": String(localized: "Sakura")
        case "toxic": String(localized: "Toxic")
        case "gold": String(localized: "Gold")
        case "silver": String(localized: "Silver")
        case "redline": String(localized: "Redline")
        default: String(localized: "Custom")
        }
    }
}

extension ChatBeam.Form {
    var title: String {
        switch self {
        case .ember: String(localized: "Embers")
        case .aurora: String(localized: "Aurora")
        case .plasma: String(localized: "Plasma")
        case .tide: String(localized: "Tide")
        case .prism: String(localized: "Prism")
        case .comet: String(localized: "Comets")
        }
    }

    var symbol: String {
        switch self {
        case .ember: "flame.fill"
        case .aurora: "sparkles"
        case .plasma: "bolt.fill"
        case .tide: "water.waves"
        case .prism: "rainbow"
        case .comet: "sparkle"
        }
    }
}
