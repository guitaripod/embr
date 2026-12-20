import Foundation

/// The beam of light along the foot of a stream's chat: its form, up to three colors, and how bright, fast and tall it
/// runs. Everyone sees ``standard`` in the app's accent; a Founding Member makes it their own (D68).
public nonisolated struct ChatBeam: Codable, Sendable, Hashable {
    public enum Form: String, Codable, Sendable, CaseIterable {
        case ember
        case aurora
        case plasma
        case tide
        case prism
        case comet
        case hearts
        case glitter
        case petals
        case bubbles
        case equalizer
        case pixels
        case horizon
        case codeRain
        case heartbeat
        case lava

        /// The form's index in the shader, which reads it as a float.
        public var shaderIndex: Float {
            Float(Self.allCases.firstIndex(of: self) ?? 0)
        }
    }

    public var form: Form
    /// One to three colors running along the beam; none follows the app's accent.
    public var colors: [ChatStyle.Ink]
    public var brightness: Double
    public var speed: Double
    public var height: Double
    /// Whether arriving messages flare it and send sparks up from it.
    public var reacts: Bool
    /// The preset it was made from, kept while nothing has been changed by hand.
    public var template: String?

    public static let brightnessRange: ClosedRange<Double> = 0.4...1.6
    public static let speedRange: ClosedRange<Double> = 0.25...2.5
    public static let heightRange: ClosedRange<Double> = 0.6...1.6
    public static let maximumColors = 3

    public init(
        form: Form,
        colors: [ChatStyle.Ink] = [],
        brightness: Double = 1,
        speed: Double = 1,
        height: Double = 1,
        reacts: Bool = true,
        template: String? = nil
    ) {
        self.form = form
        self.colors = Array(colors.prefix(Self.maximumColors))
        self.brightness = brightness.clamped(to: Self.brightnessRange)
        self.speed = speed.clamped(to: Self.speedRange)
        self.height = height.clamped(to: Self.heightRange)
        self.reacts = reacts
        self.template = template
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let form = (try? container.decode(Form.self, forKey: .form)) ?? .ember
        self.init(
            form: form,
            colors: (try? container.decode([ChatStyle.Ink].self, forKey: .colors)) ?? [],
            brightness: (try? container.decode(Double.self, forKey: .brightness)) ?? 1,
            speed: (try? container.decode(Double.self, forKey: .speed)) ?? 1,
            height: (try? container.decode(Double.self, forKey: .height)) ?? 1,
            reacts: (try? container.decode(Bool.self, forKey: .reacts)) ?? true,
            template: try? container.decode(String.self, forKey: .template)
        )
    }

    /// The beam everyone has: embers in the app's accent, flaring with the chat.
    public static let standard = ChatBeam(form: .ember, template: "standard")

    public var isStandard: Bool {
        var plain = self
        plain.template = Self.standard.template
        return plain == Self.standard
    }

    /// Whether it follows the app's accent rather than colors of its own.
    public var followsAccent: Bool { colors.isEmpty }

    /// Exactly three colors for the shader: the beam's own, repeated to fill, or the accent with a lighter and a
    /// deeper shade of it.
    public func shaderColors(accent: ChatStyle.Ink) -> [ChatStyle.Ink] {
        switch colors.count {
        case 0: [accent.mixed(with: .white, by: 0.35), accent, accent.mixed(with: .black, by: 0.25)]
        case 1: [colors[0].mixed(with: .white, by: 0.3), colors[0], colors[0].mixed(with: .black, by: 0.2)]
        case 2: [colors[0], colors[1], colors[0]]
        default: Array(colors.prefix(3))
        }
    }

    /// The same beam with one setting changed by hand, which leaves the preset it came from.
    public func changed(_ change: (inout ChatBeam) -> Void) -> ChatBeam {
        var next = self
        change(&next)
        next = ChatBeam(
            form: next.form,
            colors: next.colors,
            brightness: next.brightness,
            speed: next.speed,
            height: next.height,
            reacts: next.reacts,
            template: nil
        )
        return next
    }
}

extension ChatStyle.Ink {
    /// This color moved toward `other` by `amount`, from 0 (itself) to 1 (the other).
    public func mixed(with other: ChatStyle.Ink, by amount: Double) -> ChatStyle.Ink {
        let share = min(max(amount, 0), 1)
        return ChatStyle.Ink(
            red: red + (other.red - red) * share,
            green: green + (other.green - green) * share,
            blue: blue + (other.blue - blue) * share
        )
    }
}

extension Comparable {
    fileprivate func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
