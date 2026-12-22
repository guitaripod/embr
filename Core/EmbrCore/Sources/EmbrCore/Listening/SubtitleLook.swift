import Foundation

/// How subtitles look to a viewer who dressed them: the typeface, the color of the words and of those already said, what
/// stands behind them, an edge and a light around them, and the mark a chat message gets when the streamer reads it
/// aloud. Only the viewer's device draws it. The standard look is everyone's, as are the text size and the place on the
/// picture, which ``SubtitlePreferences`` keeps; every other look is a Founding Member's.
public nonisolated struct SubtitleLook: Codable, Sendable, Hashable {
    public typealias Ink = ChatStyle.Ink

    /// What stands behind the words.
    public enum Backing: String, Codable, Sendable, CaseIterable {
        case card
        case bubble
        case none
    }

    /// What sets the words off from the picture.
    public enum Edge: String, Codable, Sendable, CaseIterable {
        case none
        case outline
        case shadow
    }

    /// The sign in front of "Read aloud" after a chat message the streamer read out.
    public enum Mark: String, Codable, Sendable, CaseIterable {
        case tick
        case heart
        case star
        case sparkle
        case flower
        case note
        case bolt

        public var text: String {
            switch self {
            case .tick: "✓"
            case .heart: "♥\u{FE0E}"
            case .star: "★"
            case .sparkle: "✦"
            case .flower: "✿"
            case .note: "♪"
            case .bolt: "ϟ"
            }
        }
    }

    /// The preset it was made from, kept while nothing has been changed by hand.
    public var template: String?
    public var typeface: ChatStyle.Typeface
    public var text: Ink
    public var backing: Backing
    public var back: Ink
    /// How much of the picture the back hides.
    public var strength: Double
    public var edge: Edge
    public var edgeInk: Ink
    public var glow: Ink?
    /// Whether words light up as they are said.
    public var followsWords: Bool
    /// The color of the words already said; nil dims the ones to come instead.
    public var said: Ink?
    public var mark: Mark

    public static let strengths: ClosedRange<Double> = 0.2 ... 1
    /// The least contrast the words keep against what stands behind them.
    public static let contrast = 4.5

    public init(
        template: String? = nil,
        typeface: ChatStyle.Typeface = .standard,
        text: Ink = .white,
        backing: Backing = .card,
        back: Ink = .black,
        strength: Double = 0.6,
        edge: Edge = .none,
        edgeInk: Ink = .black,
        glow: Ink? = nil,
        followsWords: Bool = false,
        said: Ink? = nil,
        mark: Mark = .tick
    ) {
        self.template = template
        self.typeface = typeface
        self.text = text
        self.backing = backing
        self.back = back
        self.strength = min(max(strength, Self.strengths.lowerBound), Self.strengths.upperBound)
        self.edge = edge
        self.edgeInk = edgeInk
        self.glow = glow
        self.followsWords = followsWords
        self.said = said
        self.mark = mark
    }

    /// Reads every part that is there and leaves the rest standard, so a look saved by a later version still opens.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            template: try? container.decode(String.self, forKey: .template),
            typeface: (try? container.decode(ChatStyle.Typeface.self, forKey: .typeface)) ?? .standard,
            text: (try? container.decode(Ink.self, forKey: .text)) ?? .white,
            backing: (try? container.decode(Backing.self, forKey: .backing)) ?? .card,
            back: (try? container.decode(Ink.self, forKey: .back)) ?? .black,
            strength: (try? container.decode(Double.self, forKey: .strength)) ?? 0.6,
            edge: (try? container.decode(Edge.self, forKey: .edge)) ?? .none,
            edgeInk: (try? container.decode(Ink.self, forKey: .edgeInk)) ?? .black,
            glow: try? container.decode(Ink.self, forKey: .glow),
            followsWords: (try? container.decode(Bool.self, forKey: .followsWords)) ?? false,
            said: try? container.decode(Ink.self, forKey: .said),
            mark: (try? container.decode(Mark.self, forKey: .mark)) ?? .tick
        )
    }

    /// The look everyone has: white on a dark card, or whatever the viewer chose for captions everywhere in iOS.
    public static let standard = SubtitleLook(template: "standard")

    public var isStandard: Bool { hasStandardWords && mark == .tick }

    /// Whether the words are drawn as everyone's, whatever the mark in chat is.
    public var hasStandardWords: Bool {
        var plain = self
        plain.template = Self.standard.template
        plain.mark = .tick
        return plain == Self.standard
    }

    /// The words' color, moved only as far as it takes to be read on the back.
    public var readableText: Ink { readable(text) }
    public var readableSaid: Ink? { said.map(readable) }

    private func readable(_ ink: Ink) -> Ink {
        backing == .none ? ink : ink.readable(on: back, contrast: Self.contrast)
    }

    /// The same look with one part changed by hand, which leaves the preset it came from and may arrive at another.
    public func changed(_ change: (inout SubtitleLook) -> Void) -> SubtitleLook {
        var next = self
        change(&next)
        next.template = nil
        next.strength = min(max(next.strength, Self.strengths.lowerBound), Self.strengths.upperBound)
        return Self.templates.first { $0.unnamed == next } ?? next
    }

    private var unnamed: SubtitleLook {
        var look = self
        look.template = nil
        return look
    }
}
