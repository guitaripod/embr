import Foundation

/// How the capsule that carries a chat's name in the Chats strip moves: which effect plays on it, how strongly, and in
/// which colors. A Founding Member look, like the rest of a chat's style.
public nonisolated struct ChatCapsule: Codable, Sendable, Hashable {
    /// What plays on the capsule. The order is the shader's, so new effects go at the end.
    public enum Effect: String, Codable, Sendable, CaseIterable {
        case none
        case neon
        case comets
        case shimmer
        case aurora
        case hologram
        case embers
        case liquid
        case hearts
        case stars
        case petals
        case bolts

        /// The number the shader knows the effect by.
        public var shaderIndex: Float {
            Float(Self.allCases.firstIndex(of: self) ?? 0)
        }
    }

    public enum Strength: String, Codable, Sendable, CaseIterable {
        case subtle
        case standard
        case wild

        public var amount: Double {
            switch self {
            case .subtle: 0.55
            case .standard: 1
            case .wild: 1.6
            }
        }
    }

    public var effect: Effect
    public var strength: Strength
    /// The colors the effect is drawn in, nil for those the names in the chat take.
    public var colors: NamePalette?

    public static let plain = ChatCapsule()

    public init(_ effect: Effect = .none, strength: Strength = .standard, colors: NamePalette? = nil) {
        self.effect = effect
        self.strength = strength
        self.colors = colors
    }

    /// Reads every part that is there, so a capsule saved by a later version still opens.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        effect = (try? container.decodeIfPresent(Effect.self, forKey: .effect)) ?? .none
        strength = (try? container.decodeIfPresent(Strength.self, forKey: .strength)) ?? .standard
        colors = (try? container.decodeIfPresent(NamePalette.self, forKey: .colors)) ?? nil
    }

    /// How full a liquid capsule stands for the messages that arrived out of sight: a little when there are none, so
    /// there is always something to slosh, and nearly to the brim from a hundred on.
    public static func fill(unread: Int) -> Double {
        let share = min(1, log(1 + Double(max(0, unread))) / log(101))
        return 0.24 + 0.66 * share
    }
}

extension ChatStyle {
    /// What a capsule is painted in on a page: its fill at rest and in front, the text on each, its edge, and the three
    /// colors its effect plays in. The effect's colors are kept apart from the text, so a name reads whatever plays
    /// behind it.
    public struct CapsulePaint: Sendable, Hashable {
        public var fill: Ink
        public var text: Ink
        public var selectedFill: Ink
        public var selectedText: Ink
        public var colors: [Ink]
        public var selectedColors: [Ink]
    }

    /// The accent a chat's page gives what stands on it: its own where it reads there, moved toward the light or the
    /// dark only as far as it must be. Nil where the style has no color of its own.
    public func pageAccent(on page: Ink) -> Ink? {
        accent.map { $0.readable(on: middle ?? page) }
    }

    /// A capsule's colors on `page`, whose text is `text`, for a chat in this style. `fallback` is the app's accent, for
    /// a style with no colors of its own.
    public func capsulePaint(page: Ink, text: Ink, fallback: Ink) -> CapsulePaint {
        let fill = Self.capsuleFill(page: page, text: text)
        let own = (capsule.colors ?? names).colors
        let base = own.first ?? accent ?? fallback
        let selectedText: Ink = base.prefersDarkText ? .black : .white
        let trio = own.count >= 3 ? Array(own.prefix(3)) : [base, base.mixed(with: .white, amount: 0.35), base.mixed(with: fallback, amount: 0.5)]
        return CapsulePaint(
            fill: fill,
            text: text.readable(on: fill, contrast: Self.textContrast),
            selectedFill: base.readable(on: selectedText, contrast: Self.textContrast),
            selectedText: selectedText,
            colors: trio.map { $0.readable(on: fill, contrast: 2.2) },
            selectedColors: trio.map { $0.readable(on: selectedText, contrast: Self.textContrast) }
        )
    }

    /// The quiet fill of a capsule at rest: a little of the text color on a dark page, most of the way to white on a
    /// tinted one, and a shade darker on one so near white that a lighter capsule would not be seen.
    public static func capsuleFill(page: Ink, text: Ink) -> Ink {
        if page.luminance < 0.4 { return page.mixed(with: text, amount: 0.13) }
        return page.luminance < 0.88 ? page.mixed(with: .white, amount: 0.62) : page.mixed(with: text, amount: 0.07)
    }

    /// The most of an effect's color that may lie over a capsule at rest without its name getting hard to read.
    public static let capsuleWash = 0.3
}
