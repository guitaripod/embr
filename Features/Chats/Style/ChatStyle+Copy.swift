import UIKit
import EmbrCore

extension ChatStyle.Template {
    var title: String {
        switch id {
        case "strawberry-milk": String(localized: "Strawberry Milk", comment: "Chat style name")
        case "cotton-candy": String(localized: "Cotton Candy", comment: "Chat style name")
        case "lavender-haze": String(localized: "Lavender Haze", comment: "Chat style name")
        case "sakura": String(localized: "Sakura", comment: "Chat style name")
        case "peach-fuzz": String(localized: "Peach Fuzz", comment: "Chat style name")
        case "kitty-cafe": String(localized: "Kitty Café", comment: "Chat style name")
        case "bubblegum-night": String(localized: "Bubblegum Night", comment: "Chat style name")
        case "neon-grid": String(localized: "Neon Grid", comment: "Chat style name")
        case "stealth": String(localized: "Stealth", comment: "Chat style name")
        case "terminal": String(localized: "Terminal", comment: "Chat style name")
        case "inferno": String(localized: "Inferno", comment: "Chat style name")
        case "arctic": String(localized: "Arctic", comment: "Chat style name")
        case "synthwave": String(localized: "Synthwave", comment: "Chat style name")
        case "gold-rush": String(localized: "Gold Rush", comment: "Chat style name")
        case "paper": String(localized: "Paper", comment: "Chat style name")
        case "midnight": String(localized: "Midnight", comment: "Chat style name")
        case "forest": String(localized: "Forest", comment: "Chat style name")
        default: id
        }
    }
}

extension ChatStyle.Template.Collection {
    var title: String {
        switch self {
        case .sweet: String(localized: "Sweet", comment: "Shelf of soft, cute chat styles")
        case .bold: String(localized: "Bold", comment: "Shelf of dark, loud chat styles")
        case .calm: String(localized: "Calm", comment: "Shelf of quiet chat styles")
        }
    }
}

extension ChatStyle {
    /// What the style is called: its template's name, or Custom once a part was changed by hand.
    var title: String {
        ChatStyle.template(id: template)?.title ?? String(localized: "Custom Style", comment: "A chat style changed by hand")
    }
}

extension NamePalette {
    var title: String {
        switch self {
        case .twitch: String(localized: "Twitch", comment: "Chat name colors: each chatter's own Twitch color")
        case .candy: String(localized: "Candy", comment: "Chat name color set")
        case .pastel: String(localized: "Pastel", comment: "Chat name color set")
        case .blossom: String(localized: "Blossom", comment: "Chat name color set")
        case .peach: String(localized: "Peach", comment: "Chat name color set")
        case .berry: String(localized: "Berry", comment: "Chat name color set")
        case .neon: String(localized: "Neon", comment: "Chat name color set")
        case .synth: String(localized: "Synth", comment: "Chat name color set")
        case .acid: String(localized: "Acid", comment: "Chat name color set")
        case .fire: String(localized: "Fire", comment: "Chat name color set")
        case .ice: String(localized: "Ice", comment: "Chat name color set")
        case .gold: String(localized: "Gold", comment: "Chat name color set")
        case .forest: String(localized: "Forest", comment: "Chat name color set")
        case .muted: String(localized: "Muted", comment: "Chat name color set")
        }
    }
}

extension ChatStyle.Pattern {
    var title: String {
        switch self {
        case .none: String(localized: "No Pattern", comment: "Chat background pattern")
        case .hearts: String(localized: "Hearts", comment: "Chat background pattern")
        case .sparkles: String(localized: "Sparkles", comment: "Chat background pattern")
        case .stars: String(localized: "Stars", comment: "Chat background pattern")
        case .petals: String(localized: "Flowers", comment: "Chat background pattern")
        case .paws: String(localized: "Paws", comment: "Chat background pattern")
        case .clouds: String(localized: "Clouds", comment: "Chat background pattern")
        case .dots: String(localized: "Dots", comment: "Chat background pattern")
        case .grid: String(localized: "Grid", comment: "Chat background pattern")
        case .scanlines: String(localized: "Scanlines", comment: "Chat background pattern")
        case .hexes: String(localized: "Hexagons", comment: "Chat background pattern")
        case .bolts: String(localized: "Bolts", comment: "Chat background pattern")
        case .flames: String(localized: "Flames", comment: "Chat background pattern")
        }
    }

    /// The symbol its chip shows.
    var chipSymbol: String {
        ChatPattern.symbol(self) ?? {
            switch self {
            case .dots: "circle.grid.2x2.fill"
            case .grid: "square.grid.3x3"
            case .scanlines: "line.3.horizontal"
            default: "circle.slash"
            }
        }()
    }
}

extension ChatStyle.Separator {
    var title: String {
        switch self {
        case .colon: String(localized: "Colon", comment: "What stands between a chat name and its message")
        case .heart: String(localized: "Heart", comment: "What stands between a chat name and its message")
        case .sparkle: String(localized: "Sparkle", comment: "What stands between a chat name and its message")
        case .star: String(localized: "Star", comment: "What stands between a chat name and its message")
        case .flower: String(localized: "Flower", comment: "What stands between a chat name and its message")
        case .chevron: String(localized: "Arrow", comment: "What stands between a chat name and its message")
        case .bolt: String(localized: "Bolt", comment: "What stands between a chat name and its message")
        }
    }
}

extension ChatCapsule.Effect {
    var title: String {
        switch self {
        case .none: String(localized: "No Effect", comment: "Capsule effect: nothing plays on the capsule")
        case .neon: String(localized: "Neon")
        case .comets: String(localized: "Comets")
        case .shimmer: String(localized: "Shimmer", comment: "Capsule effect: a sheen that runs across polished metal")
        case .aurora: String(localized: "Aurora")
        case .hologram: String(localized: "Hologram", comment: "Capsule effect: rainbow foil")
        case .embers: String(localized: "Embers")
        case .liquid: String(localized: "Liquid", comment: "Capsule effect: the capsule fills like a glass as messages arrive")
        case .hearts: String(localized: "Hearts")
        case .stars: String(localized: "Stars")
        case .petals: String(localized: "Petals")
        case .bolts: String(localized: "Bolts")
        }
    }
}

extension ChatCapsule.Strength {
    var title: String {
        switch self {
        case .subtle: String(localized: "Subtle", comment: "How strongly a capsule's effect shows: the least")
        case .standard: String(localized: "Standard")
        case .wild: String(localized: "Wild", comment: "How strongly a capsule's effect shows: the most")
        }
    }
}

extension ChatStyle.Density {
    var title: String {
        switch self {
        case .compact: String(localized: "Compact", comment: "Chat message spacing")
        case .standard: String(localized: "Standard", comment: "Chat message spacing")
        case .roomy: String(localized: "Roomy", comment: "Chat message spacing")
        }
    }
}
