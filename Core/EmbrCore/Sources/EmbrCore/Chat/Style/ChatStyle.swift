import Foundation

/// How one open chat looks to the viewer who styled it: the page behind it and a pattern on it, the colors of names,
/// text and mentions, a typeface, what stands between a name and its message, bubbles and glowing names, what plays on the
/// capsule with its name, and the text size and spacing. Only the viewer's device draws it; nobody else in the chat sees it.
///
/// The text size and spacing are free for everyone (`freeParts`); every other part is a Founding Member look.
public nonisolated struct ChatStyle: Codable, Sendable, Hashable {
    /// An opaque color, kept as one 24-bit number so a style stays small on disk.
    public struct Ink: Codable, Sendable, Hashable {
        public let rgb: UInt32

        public init(_ rgb: UInt32) {
            self.rgb = rgb & 0xFFFFFF
        }

        public init(red: Double, green: Double, blue: Double) {
            let channel = { (value: Double) in UInt32((min(1, max(0, value)) * 255).rounded()) }
            self.init(channel(red) << 16 | channel(green) << 8 | channel(blue))
        }

        public init(_ color: ChatColor) {
            self.init(UInt32(color.red) << 16 | UInt32(color.green) << 8 | UInt32(color.blue))
        }

        public var red: Double { Double((rgb >> 16) & 0xFF) / 255 }
        public var green: Double { Double((rgb >> 8) & 0xFF) / 255 }
        public var blue: Double { Double(rgb & 0xFF) / 255 }

        public static let white = Ink(0xFFFFFF)
        public static let black = Ink(0x000000)

        /// Whether text on a surface of this color is black rather than white.
        public var prefersDarkText: Bool { luminance > 0.36 }

        /// The relative luminance WCAG defines, from 0 for black to 1 for white.
        public var luminance: Double {
            let linear = { (value: Double) in value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        /// The WCAG contrast ratio between two colors, from 1 to 21.
        public func contrast(with other: Ink) -> Double {
            let lighter = max(luminance, other.luminance)
            let darker = min(luminance, other.luminance)
            return (lighter + 0.05) / (darker + 0.05)
        }

        /// This color moved `amount` of the way to another.
        public func mixed(with other: Ink, amount: Double) -> Ink {
            let t = min(1, max(0, amount))
            return Ink(red: red + (other.red - red) * t, green: green + (other.green - green) * t, blue: blue + (other.blue - blue) * t)
        }

        /// This color, lightened on a dark page or darkened on a light one only as far as it takes to read at the
        /// given contrast, so a name keeps its hue.
        public func readable(on page: Ink, contrast target: Double = ChatStyle.nameContrast) -> Ink {
            guard contrast(with: page) < target else { return self }
            let toward: Ink = page.luminance < 0.4 ? .white : .black
            var low = 0.0
            var high = 1.0
            for _ in 0..<14 {
                let middle = (low + high) / 2
                if mixed(with: toward, amount: middle).contrast(with: page) >= target { high = middle } else { low = middle }
            }
            return mixed(with: toward, amount: high)
        }
    }

    /// A pattern drawn faintly over the page.
    public enum Pattern: String, Codable, Sendable, CaseIterable {
        case none
        case hearts
        case sparkles
        case stars
        case petals
        case paws
        case clouds
        case dots
        case grid
        case scanlines
        case hexes
        case bolts
        case flames
    }

    public enum Typeface: String, Codable, Sendable, CaseIterable {
        case standard
        case rounded
        case serif
        case mono
    }

    /// What stands between a name and its message.
    public enum Separator: String, Codable, Sendable, CaseIterable {
        case colon
        case heart
        case sparkle
        case star
        case flower
        case chevron
        case bolt

        public var text: String {
            switch self {
            case .colon: ": "
            case .heart: " ♡ "
            case .sparkle: " ✦ "
            case .star: " ☆ "
            case .flower: " ✿ "
            case .chevron: " › "
            case .bolt: " ϟ "
            }
        }
    }

    /// How close the messages sit: free for everyone.
    public enum Density: String, Codable, Sendable, CaseIterable {
        case compact
        case standard
        case roomy
    }

    /// The template this style started from, until a part of it is changed by hand.
    public var template: String?
    /// The page color, nil for the app's own; with `pageEnd` it is a gradient from top to bottom.
    public var page: Ink?
    public var pageEnd: Ink?
    /// The message text color on a page of the style's own.
    public var text: Ink?
    public var pattern: Pattern
    public var patternInk: Ink?
    public var names: NamePalette
    public var nameGlow: Bool
    public var bubbles: Bool
    public var typeface: Typeface
    public var separator: Separator
    /// What plays on the capsule with the chat's name.
    public var capsule: ChatCapsule
    /// The chat text size against the app's own setting: 1 is the same.
    public var textScale: Double
    public var density: Density

    /// The least contrast a name keeps against the page: names are bold, so the large-text rule of WCAG.
    public static let nameContrast = 3.0
    /// The least contrast message text keeps against the page.
    public static let textContrast = 4.5
    /// The text sizes a chat can take, against the app's own.
    public static let textScales: [Double] = [0.85, 1.0, 1.15, 1.3, 1.5]

    public static let plain = ChatStyle()

    public init(
        template: String? = nil,
        page: Ink? = nil,
        pageEnd: Ink? = nil,
        text: Ink? = nil,
        pattern: Pattern = .none,
        patternInk: Ink? = nil,
        names: NamePalette = .twitch,
        nameGlow: Bool = false,
        bubbles: Bool = false,
        typeface: Typeface = .standard,
        separator: Separator = .colon,
        capsule: ChatCapsule = .plain,
        textScale: Double = 1,
        density: Density = .standard
    ) {
        self.template = template
        self.page = page
        self.pageEnd = pageEnd
        self.text = text
        self.pattern = pattern
        self.patternInk = patternInk
        self.names = names
        self.nameGlow = nameGlow
        self.bubbles = bubbles
        self.typeface = typeface
        self.separator = separator
        self.capsule = capsule
        self.textScale = textScale
        self.density = density
    }

    /// Reads every part that is there and leaves the rest as a plain chat has it, so a style saved by a later version
    /// still opens. A template saved before capsules had effects takes the one it has now.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let plain = ChatStyle()
        template = try container.decodeIfPresent(String.self, forKey: .template)
        page = try container.decodeIfPresent(Ink.self, forKey: .page)
        pageEnd = try container.decodeIfPresent(Ink.self, forKey: .pageEnd)
        text = try container.decodeIfPresent(Ink.self, forKey: .text)
        pattern = (try? container.decodeIfPresent(Pattern.self, forKey: .pattern)) ?? plain.pattern
        patternInk = try container.decodeIfPresent(Ink.self, forKey: .patternInk)
        names = (try? container.decodeIfPresent(NamePalette.self, forKey: .names)) ?? plain.names
        nameGlow = try container.decodeIfPresent(Bool.self, forKey: .nameGlow) ?? plain.nameGlow
        bubbles = try container.decodeIfPresent(Bool.self, forKey: .bubbles) ?? plain.bubbles
        typeface = (try? container.decodeIfPresent(Typeface.self, forKey: .typeface)) ?? plain.typeface
        separator = (try? container.decodeIfPresent(Separator.self, forKey: .separator)) ?? plain.separator
        capsule = (try? container.decodeIfPresent(ChatCapsule.self, forKey: .capsule))
            ?? ChatStyle.template(id: template)?.style.capsule ?? plain.capsule
        textScale = ChatStyle.nearestScale(try container.decodeIfPresent(Double.self, forKey: .textScale) ?? plain.textScale)
        density = (try? container.decodeIfPresent(Density.self, forKey: .density)) ?? plain.density
    }

    /// The parts everyone can change: the text size and spacing, with every look left plain.
    public var freeParts: ChatStyle {
        ChatStyle(textScale: textScale, density: density)
    }

    /// Whether any part of the style is a Founding Member look.
    public var hasLooks: Bool {
        var looks = self
        looks.textScale = 1
        looks.density = .standard
        looks.template = nil
        return looks != ChatStyle.plain
    }

    /// Whether the page is dark enough that the chat on it is drawn in the dark appearance; nil keeps the app's own.
    public var isDark: Bool? {
        middle.map { $0.luminance < 0.4 }
    }

    /// The page color halfway down, which text is read against.
    public var middle: Ink? {
        guard let page else { return nil }
        guard let pageEnd else { return page }
        return page.mixed(with: pageEnd, amount: 0.5)
    }

    /// The fill of a message bubble on a page of the style's own: on a dark page a little of the text color, on a light
    /// one most of the way to white.
    public var bubbleInk: Ink? {
        guard bubbles, let middle else { return nil }
        if middle.luminance < 0.4 {
            return middle.mixed(with: text ?? .white, amount: 0.11)
        }
        return middle.mixed(with: .white, amount: 0.62)
    }

    /// The message text on the page, kept readable.
    public var readableText: Ink? {
        guard let middle else { return nil }
        let base = text ?? (middle.luminance < 0.4 ? .white : .black)
        return base.readable(on: middle, contrast: Self.textContrast)
    }

    /// The color of mentions of the viewer: the palette's first color, or the pattern's ink.
    public var accent: Ink? {
        names.colors.first ?? patternInk
    }

    /// The color an author's name takes from the palette, always the same for the same person; nil keeps their
    /// Twitch color.
    public func paletteInk(for authorID: String) -> Ink? {
        let colors = names.colors
        guard !colors.isEmpty else { return nil }
        return colors[Self.stableIndex(authorID, count: colors.count)]
    }

    /// An author's name color on the style's own page and its bubbles, kept readable: from the palette, or their Twitch color, or the
    /// accent when they have none. Nil when the page is the app's own, which reads the color as it always has.
    public func nameInk(for authorID: String, twitch: ChatColor?) -> Ink? {
        guard let middle else { return nil }
        return readableName(paletteInk(for: authorID) ?? twitch.map(Ink.init) ?? accent ?? (middle.luminance < 0.4 ? .white : .black))
    }

    /// A name color made readable on the style's own page and on its bubbles; nil on the app's own page.
    public func readableName(_ base: Ink) -> Ink? {
        guard let middle else { return nil }
        let onPage = base.readable(on: middle)
        return bubbleInk.map { onPage.readable(on: $0) } ?? onPage
    }

    /// The page, text and pattern of another style, with this one's names, typeface and the rest left as they are.
    public func withBackdrop(of other: ChatStyle) -> ChatStyle {
        var next = self
        next.template = nil
        next.page = other.page
        next.pageEnd = other.pageEnd
        next.text = other.text
        next.patternInk = other.patternInk ?? patternInk
        return next
    }

    /// An index for an id that every launch and device agrees on: FNV-1a, not Swift's seeded hash.
    public static func stableIndex(_ id: String, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return Int(hash % UInt64(count))
    }

    /// The text size in the list nearest to the one asked for.
    public static func nearestScale(_ scale: Double) -> Double {
        textScales.min { abs($0 - scale) < abs($1 - scale) } ?? 1
    }
}
