import Foundation

/// The colors names take in a styled chat: Twitch's own, or a set each chatter is given one of.
public nonisolated enum NamePalette: String, Codable, Sendable, CaseIterable {
    case twitch
    case candy
    case pastel
    case blossom
    case peach
    case berry
    case neon
    case synth
    case acid
    case fire
    case ice
    case gold
    case forest
    case muted

    public var colors: [ChatStyle.Ink] {
        switch self {
        case .twitch: []
        case .candy: Self.inks(0xFF4FA3, 0xFF8AD8, 0xB98CFF, 0x7CC8FF, 0xFFA77A)
        case .pastel: Self.inks(0xF7A8C8, 0xC9B6FF, 0xA8E6CF, 0xFFD3A5, 0xA0D8F1)
        case .blossom: Self.inks(0xD9467A, 0xB05FA8, 0xE07A5F, 0x5E8C6A)
        case .peach: Self.inks(0xE85D75, 0xF08A5D, 0xB56576, 0x6D597A)
        case .berry: Self.inks(0x9B5DE5, 0xF15BB5, 0x00A6E0, 0xFF6F91)
        case .neon: Self.inks(0x00F0FF, 0xFF2EC4, 0xB6FF00, 0xFFE600, 0x8A5CFF)
        case .synth: Self.inks(0xFF2EC4, 0x00F0FF, 0xFFE600, 0x9D7BFF)
        case .acid: Self.inks(0x39FF14, 0xB6FF00, 0x00FF9C, 0xE6FF00)
        case .fire: Self.inks(0xFF5A1F, 0xFFB300, 0xFF2E4D, 0xFF8A00)
        case .ice: Self.inks(0x7FDBFF, 0x4FC3F7, 0xB388FF, 0xE0F7FA)
        case .gold: Self.inks(0xE6C35C, 0xF1E6CC, 0xC9A227, 0xD4A373)
        case .forest: Self.inks(0x8FD694, 0xD4E09B, 0xF6C28B, 0x9AD1D4)
        case .muted: Self.inks(0x8E969F, 0xC4C9D0, 0x7D8F69, 0xA69F7E, 0x6E7C8A)
        }
    }

    private static func inks(_ values: UInt32...) -> [ChatStyle.Ink] {
        values.map(ChatStyle.Ink.init)
    }
}

extension ChatStyle {
    /// A finished style with a name, to start from.
    public struct Template: Sendable, Identifiable, Hashable {
        /// The shelves templates sit on: soft and cute, dark and loud, quiet.
        public enum Collection: String, Sendable, CaseIterable {
            case sweet
            case bold
            case calm
        }

        public let id: String
        public let collection: Collection
        public let style: ChatStyle

        init(_ id: String, _ collection: Collection, _ style: ChatStyle) {
            self.id = id
            self.collection = collection
            var named = style
            named.template = id
            self.style = named
        }
    }

    public static func template(id: String?) -> Template? {
        guard let id else { return nil }
        return templates.first { $0.id == id }
    }

    /// This style with the looks of a template, keeping its own text size and spacing.
    public func wearing(_ template: Template) -> ChatStyle {
        var next = template.style
        next.textScale = textScale
        next.density = density
        return next
    }

    public static let templates: [Template] = sweet + bold + calm

    private static let sweet: [Template] = [
        Template("strawberry-milk", .sweet, ChatStyle(
            page: Ink(0xFFE9F0), pageEnd: Ink(0xFFD3E2), text: Ink(0x5B2338),
            pattern: .hearts, patternInk: Ink(0xFF8FB5), names: .candy, bubbles: true, typeface: .rounded, separator: .heart,
            capsule: ChatCapsule(.hearts)
        )),
        Template("cotton-candy", .sweet, ChatStyle(
            page: Ink(0xFFD9EE), pageEnd: Ink(0xCDE8FF), text: Ink(0x46355E),
            pattern: .sparkles, patternInk: Ink(0xFFFFFF), names: .berry, bubbles: true, typeface: .rounded, separator: .sparkle,
            capsule: ChatCapsule(.aurora)
        )),
        Template("lavender-haze", .sweet, ChatStyle(
            page: Ink(0x2B1F44), pageEnd: Ink(0x3F2A62), text: Ink(0xF2E9FF),
            pattern: .stars, patternInk: Ink(0xC9B6FF), names: .pastel, nameGlow: true, bubbles: true, typeface: .rounded, separator: .star,
            capsule: ChatCapsule(.stars)
        )),
        Template("sakura", .sweet, ChatStyle(
            page: Ink(0xFFF2F4), pageEnd: Ink(0xFFE2E9), text: Ink(0x4F2A33),
            pattern: .petals, patternInk: Ink(0xF3A0B5), names: .blossom, typeface: .serif, separator: .flower,
            capsule: ChatCapsule(.petals)
        )),
        Template("peach-fuzz", .sweet, ChatStyle(
            page: Ink(0xFFF3E8), pageEnd: Ink(0xFFE1CC), text: Ink(0x5A3726),
            pattern: .clouds, patternInk: Ink(0xFFC9A6), names: .peach, bubbles: true, typeface: .rounded, separator: .flower,
            capsule: ChatCapsule(.liquid)
        )),
        Template("kitty-cafe", .sweet, ChatStyle(
            page: Ink(0xF5EEFF), pageEnd: Ink(0xEBDFFF), text: Ink(0x3E3157),
            pattern: .paws, patternInk: Ink(0xCDB8F3), names: .berry, bubbles: true, typeface: .rounded, separator: .heart,
            capsule: ChatCapsule(.hearts)
        )),
        Template("bubblegum-night", .sweet, ChatStyle(
            page: Ink(0x2E0822), pageEnd: Ink(0x4A0D38), text: Ink(0xFFE4F2),
            pattern: .dots, patternInk: Ink(0xFF5FAF), names: .candy, nameGlow: true, typeface: .rounded, separator: .heart,
            capsule: ChatCapsule(.neon)
        )),
    ]

    private static let bold: [Template] = [
        Template("neon-grid", .bold, ChatStyle(
            page: Ink(0x060913), pageEnd: Ink(0x0A1024), text: Ink(0xD6F5FF),
            pattern: .grid, patternInk: Ink(0x18D8FF), names: .neon, nameGlow: true, typeface: .mono, separator: .chevron,
            capsule: ChatCapsule(.bolts)
        )),
        Template("stealth", .bold, ChatStyle(
            page: Ink(0x000000), text: Ink(0xB4B9C1),
            names: .muted, typeface: .mono, separator: .chevron,
            capsule: ChatCapsule(.comets, strength: .subtle)
        )),
        Template("terminal", .bold, ChatStyle(
            page: Ink(0x020502), pageEnd: Ink(0x061006), text: Ink(0x7CFF6B),
            pattern: .scanlines, patternInk: Ink(0x39FF14), names: .acid, nameGlow: true, typeface: .mono, separator: .chevron,
            capsule: ChatCapsule(.neon)
        )),
        Template("inferno", .bold, ChatStyle(
            page: Ink(0x160604), pageEnd: Ink(0x2E0B04), text: Ink(0xFFE3D3),
            pattern: .flames, patternInk: Ink(0xFF6A2B), names: .fire, nameGlow: true, separator: .bolt,
            capsule: ChatCapsule(.embers)
        )),
        Template("arctic", .bold, ChatStyle(
            page: Ink(0x05111D), pageEnd: Ink(0x0A2236), text: Ink(0xDDF3FF),
            pattern: .hexes, patternInk: Ink(0x6CCFF6), names: .ice, bubbles: true, separator: .chevron,
            capsule: ChatCapsule(.liquid)
        )),
        Template("synthwave", .bold, ChatStyle(
            page: Ink(0x1B0636), pageEnd: Ink(0x470B4D), text: Ink(0xFCE8FF),
            pattern: .grid, patternInk: Ink(0xFF2EC4), names: .synth, nameGlow: true, separator: .sparkle,
            capsule: ChatCapsule(.hologram)
        )),
        Template("gold-rush", .bold, ChatStyle(
            page: Ink(0x0E0B06), pageEnd: Ink(0x1A1409), text: Ink(0xF1E6CC),
            pattern: .bolts, patternInk: Ink(0xC9A227), names: .gold, typeface: .serif, separator: .sparkle,
            capsule: ChatCapsule(.shimmer)
        )),
    ]

    private static let calm: [Template] = [
        Template("paper", .calm, ChatStyle(
            page: Ink(0xFAF6EE), text: Ink(0x2A2723), typeface: .serif
        )),
        Template("midnight", .calm, ChatStyle(
            page: Ink(0x0A0F1F), pageEnd: Ink(0x111A35), text: Ink(0xE4E9F5),
            pattern: .stars, patternInk: Ink(0x8FA3FF),
            capsule: ChatCapsule(.stars, strength: .subtle)
        )),
        Template("forest", .calm, ChatStyle(
            page: Ink(0x0D1912), pageEnd: Ink(0x15281C), text: Ink(0xE2F1E6),
            pattern: .dots, patternInk: Ink(0x6FBF73), names: .forest, bubbles: true, typeface: .rounded,
            capsule: ChatCapsule(.aurora, strength: .subtle)
        )),
    ]
}
