import Foundation

/// A line of chat a link carries between friends, "Name:words" in its address and kept nowhere else. The site leaves out a
/// line that is more than words, so one is only ever made here when the site will show it. Mirrors
/// `services/embr-link/src/line.ts`.
public nonisolated struct SharedLine: Sendable, Hashable {
    public let name: String?
    public let text: String

    /// How many lines a link carries, how long one is, and how long a name.
    public static let limit = 6
    public static let textLimit = 100
    public static let nameLimit = 20

    public enum Refusal: Sendable, Equatable {
        case empty
        case tooLong
        /// It holds a link, a handle or a phone number, which no shared page shows.
        case link
        case unkind
    }

    /// The line, or nil when the site would not show it.
    public init?(name: String?, text: String) {
        guard Self.refusal(of: text) == nil else { return nil }
        self.name = name.flatMap(Self.name)
        self.text = Self.tidy(text)
    }

    /// The chat a link of the site carries, oldest first, without the lines its page would leave out.
    public static func lines(in url: URL) -> [SharedLine] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems ?? []
        return items.filter { $0.name == "c" }.suffix(limit).compactMap { item in
            guard let value = item.value?.replacingOccurrences(of: "+", with: "%20").removingPercentEncoding,
                  let split = value.firstIndex(of: ":") else { return nil }
            return SharedLine(name: String(value[..<split]), text: String(value[value.index(after: split)...]))
        }
    }

    public static func refusal(of text: String) -> Refusal? {
        let words = tidy(text)
        if words.isEmpty { return .empty }
        if words.unicodeScalars.count > textLimit { return .tooLong }
        if isMatch(words, slurs) { return .unkind }
        return isMatch(words, suspicious) ? .link : nil
    }

    /// The name as the site writes it: letters, digits, spaces and underscores, or nil for anything else.
    public static func name(_ value: String) -> String? {
        let name = tidy(value)
        guard !name.isEmpty, name.unicodeScalars.count <= nameLimit, isMatch(name, "^[\\p{L}\\p{N}_ ]+$"), !isMatch(name, slurs) else { return nil }
        return name
    }

    var value: String { "\(name ?? ""):\(text)" }

    private static let suspicious = "://|www\\.|@|\\b[\\p{L}\\p{N}-]{2,}\\.(?:[a-z]{2,})(?:/|\\b)|\\d[\\d\\s().-]{6,}\\d"
    private static let slurs = "n[i1!]gg+(?:[ae3]|er|uh)|f[a4]gg?[o0]t|\\bfag\\b|k[i1]ke\\b|tr[a4]nn(?:y|ie)|ch[i1]nk\\b|r[e3]t[a4]rd"
    private static let unseen = "[\\p{Cc}\\p{Zl}\\p{Zp}\\u061C\\u200B\\u200E\\u200F\\u202A-\\u202E\\u2060-\\u2069\\uFEFF]+"

    private static func isMatch(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func tidy(_ value: String) -> String {
        value.replacingOccurrences(of: unseen, with: " ", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }
}
