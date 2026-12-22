import EmbrCore
import Foundation

extension SubtitleLook {
    /// The look's name: its preset's, or Custom once something was changed by hand.
    var title: String {
        guard let template else { return String(localized: "Custom") }
        return Self.title(ofTemplate: template)
    }

    static func title(ofTemplate id: String) -> String {
        switch id {
        case "standard": String(localized: "Standard")
        case "film": String(localized: "Film Night", comment: "Subtitle look: yellow with a black outline, as at the movies")
        case "clear": String(localized: "Just Words", comment: "Subtitle look: white words with only a shadow behind them, nothing covering the picture")
        case "teletext": String(localized: "Teletext", comment: "Subtitle look: typewriter letters on solid black, as closed captions on old televisions")
        case "paper": String(localized: "Paper", comment: "App icon name")
        case "midnight": String(localized: "Midnight", comment: "App icon name")
        case "karaoke": String(localized: "Karaoke", comment: "Subtitle look: words turn pink as they are said")
        case "neon": String(localized: "Neon", comment: "App icon name")
        case "comic": String(localized: "Comic", comment: "Subtitle look: black words in a white speech bubble")
        case "fansub": String(localized: "Fansub", comment: "Subtitle look: white with a violet outline, as anime fans subtitle")
        case "terminal": String(localized: "Terminal", comment: "Subtitle look: green typewriter letters on black, as an old computer")
        case "campfire": String(localized: "Campfire")
        case "sakura": String(localized: "Sakura")
        case "arcade": String(localized: "Arcade")
        case "gold": String(localized: "Gold")
        case "frost": String(localized: "Frost", comment: "Subtitle look: ice blue with a glow")
        default: String(localized: "Custom")
        }
    }
}

extension SubtitleLook.Shelf {
    var title: String {
        switch self {
        case .calm: String(localized: "Easy to Read", comment: "Shelf of calm subtitle looks")
        case .show: String(localized: "Showtime", comment: "Shelf of loud subtitle looks")
        }
    }
}

extension SubtitleLook.Backing {
    var title: String {
        switch self {
        case .card: String(localized: "Card", comment: "What stands behind subtitles: a rounded card")
        case .bubble: String(localized: "Bubble", comment: "What stands behind subtitles: a speech bubble")
        case .none: String(localized: "Nothing", comment: "What stands behind subtitles: nothing")
        }
    }
}

extension SubtitleLook.Edge {
    var title: String {
        switch self {
        case .none: String(localized: "None", comment: "The edge around subtitle letters: none")
        case .outline: String(localized: "Outline", comment: "The edge around subtitle letters")
        case .shadow: String(localized: "Shadow", comment: "The edge around subtitle letters")
        }
    }
}

extension SubtitleLook.Mark {
    var title: String {
        switch self {
        case .tick: String(localized: "Tick", comment: "The mark after a chat message the streamer read aloud")
        case .heart: String(localized: "Heart", comment: "The mark after a chat message the streamer read aloud")
        case .star: String(localized: "Star", comment: "The mark after a chat message the streamer read aloud")
        case .sparkle: String(localized: "Sparkle", comment: "The mark after a chat message the streamer read aloud")
        case .flower: String(localized: "Flower", comment: "The mark after a chat message the streamer read aloud")
        case .note: String(localized: "Music Note", comment: "The mark after a chat message the streamer read aloud")
        case .bolt: String(localized: "Lightning Bolt", comment: "The mark after a chat message the streamer read aloud")
        }
    }
}
