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
        case "love-bomb": String(localized: "Love Bomb")
        case "kawaii": String(localized: "Kawaii")
        case "bubble-tea": String(localized: "Bubble Tea")
        case "glitter-bomb": String(localized: "Glitter Bomb")
        case "idol-stage": String(localized: "Idol Stage")
        case "cotton-candy": String(localized: "Cotton Candy")
        case "cozy-cabin": String(localized: "Cozy Cabin")
        case "arcade": String(localized: "Arcade")
        case "retro-fire": String(localized: "Retro Fire")
        case "synthwave": String(localized: "Synthwave")
        case "code-rain": String(localized: "Code Rain")
        case "tracer": String(localized: "Tracer")
        case "overclock": String(localized: "Overclock")
        case "full-hype": String(localized: "Full Hype")
        case "bass-drop": String(localized: "Bass Drop")
        case "purple-reign": String(localized: "Purple Reign")
        case "confetti": String(localized: "Confetti")
        case "champion": String(localized: "Champion")
        case "lofi-night": String(localized: "Lo-Fi Night")
        case "sunset-drive": String(localized: "Sunset Drive")
        case "deep-sea": String(localized: "Deep Sea")
        case "moonlight": String(localized: "Moonlight")
        case "vital-signs": String(localized: "Vital Signs")
        case "fright-night": String(localized: "Fright Night")
        case "haunted": String(localized: "Haunted")
        case "lava": String(localized: "Lava Lamp")
        case "witching-hour": String(localized: "Witching Hour")
        default: String(localized: "Custom")
        }
    }
}

extension ChatBeam.Shelf {
    var title: String {
        switch self {
        case .classic: String(localized: "Classics")
        case .cozy: String(localized: "Cute & Cozy")
        case .gamer: String(localized: "Gamer")
        case .hype: String(localized: "Hype")
        case .chill: String(localized: "Chill")
        case .spooky: String(localized: "Spooky")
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
        case .hearts: String(localized: "Hearts")
        case .glitter: String(localized: "Glitter")
        case .petals: String(localized: "Petals")
        case .bubbles: String(localized: "Bubbles")
        case .equalizer: String(localized: "Equalizer")
        case .pixels: String(localized: "Pixels")
        case .horizon: String(localized: "Horizon")
        case .codeRain: String(localized: "Code Rain")
        case .heartbeat: String(localized: "Heartbeat")
        case .lava: String(localized: "Lava")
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
        case .hearts: "heart.fill"
        case .glitter: "star.fill"
        case .petals: "leaf.fill"
        case .bubbles: "bubbles.and.sparkles.fill"
        case .equalizer: "waveform"
        case .pixels: "square.grid.3x3.fill"
        case .horizon: "sun.horizon.fill"
        case .codeRain: "chevron.left.forwardslash.chevron.right"
        case .heartbeat: "waveform.path.ecg"
        case .lava: "drop.fill"
        }
    }
}
