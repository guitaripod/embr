import Foundation

/// What a viewer wants written on the picture.
public nonisolated enum SubtitleChoice: Sendable, Hashable {
    case off
    /// The streamer's words in the language they are spoken in.
    case asSpoken
    /// In this language, given as an identifier such as "en" or "pt-BR".
    case translated(String)

    private static let prefix = "to:"

    public init(stored: String?) {
        switch stored {
        case "spoken": self = .asSpoken
        case let text? where text.hasPrefix(Self.prefix) && text.count > Self.prefix.count: self = .translated(String(text.dropFirst(Self.prefix.count)))
        default: self = .off
        }
    }

    /// The value settings keep for it: nothing for off, the default.
    public var stored: String? {
        switch self {
        case .off: nil
        case .asSpoken: "spoken"
        case .translated(let language): Self.prefix + language
        }
    }
}

/// How a viewer wants streams written down. Two choices are remembered, one for streamers who speak a language the
/// viewer reads and one for all others, so subtitles turned on for a Japanese stream stay on for the next one in Spanish
/// and never appear over a stream the viewer understands.
public nonisolated struct SubtitlePreferences: Codable, Sendable, Equatable {
    public var own: String?
    public var foreign: String?
    /// Text size beside the standard one; nil is 1.
    public var scale: Double?
    public var atTop: Bool?
    public var onMobileData: Bool?
    public var writesSlurs: Bool?
    public var ticks: Bool?
    public var buzzes: Bool?

    public static let standard = SubtitlePreferences()
    public static let scales: ClosedRange<Double> = 0.7 ... 2

    public init(
        own: String? = nil, foreign: String? = nil, scale: Double? = nil, atTop: Bool? = nil, onMobileData: Bool? = nil,
        writesSlurs: Bool? = nil, ticks: Bool? = nil, buzzes: Bool? = nil
    ) {
        self.own = own
        self.foreign = foreign
        self.scale = scale
        self.atTop = atTop
        self.onMobileData = onMobileData
        self.writesSlurs = writesSlurs
        self.ticks = ticks
        self.buzzes = buzzes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            own: try? container.decode(String.self, forKey: .own),
            foreign: try? container.decode(String.self, forKey: .foreign),
            scale: try? container.decode(Double.self, forKey: .scale),
            atTop: try? container.decode(Bool.self, forKey: .atTop),
            onMobileData: try? container.decode(Bool.self, forKey: .onMobileData),
            writesSlurs: try? container.decode(Bool.self, forKey: .writesSlurs),
            ticks: try? container.decode(Bool.self, forKey: .ticks),
            buzzes: try? container.decode(Bool.self, forKey: .buzzes)
        )
    }

    /// What to write on a stream spoken in `spoken` for someone who reads `languages`, their own first. A translation
    /// into the language already spoken is the words as spoken.
    public func choice(for spoken: String?, reading languages: [String]) -> SubtitleChoice {
        let choice = SubtitleChoice(stored: Self.isRead(spoken, by: languages) ? own : foreign)
        guard case .translated(let target) = choice, let spoken,
              SpokenLanguage.code(of: target) == SpokenLanguage.code(of: spoken) else { return choice }
        return .asSpoken
    }

    /// Remembers what the viewer picked on a stream spoken in `spoken`, for every stream of the same kind.
    public mutating func choose(_ choice: SubtitleChoice, for spoken: String?, reading languages: [String]) {
        if Self.isRead(spoken, by: languages) { own = choice.stored } else { foreign = choice.stored }
    }

    public static func isRead(_ spoken: String?, by languages: [String]) -> Bool {
        guard let spoken else { return false }
        let code = SpokenLanguage.code(of: spoken)
        return languages.contains { SpokenLanguage.code(of: $0) == code }
    }

    public var textScale: Double { min(max(scale ?? 1, Self.scales.lowerBound), Self.scales.upperBound) }
    public var usesMobileData: Bool { onMobileData ?? false }
    public var hidesSlurs: Bool { !(writesSlurs ?? false) }
    /// Whether a message the streamer reads aloud is marked in chat.
    public var marksAnswers: Bool { ticks ?? true }
    /// Whether the phone buzzes a moment before the streamer reads the viewer's own message.
    public var buzzesForAnswers: Bool { buzzes ?? true }
}
