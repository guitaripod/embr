import Foundation

/// How a language is written and what Twitch calls it, for the parts of listening that depend on it.
public enum SpokenLanguage {
    /// Languages written without spaces, whose speech is cut and joined letter by letter.
    private static let unspaced: Set<String> = ["ja", "zh", "yue"]

    /// What stands between two words of `language`, given as an identifier such as "ja-JP".
    public static func joiner(for language: String) -> String {
        unspaced.contains(code(of: language)) ? "" : " "
    }

    /// The language a stream says it is in, as an identifier a speech engine understands, or nil when Twitch's label
    /// names none ("other") or one nobody speaks aloud (American Sign Language). Twitch labels Mandarin "zh" and
    /// Cantonese "zh-hk".
    public static func identifier(forTwitch label: String?) -> String? {
        guard let label = label?.lowercased().trimmingCharacters(in: .whitespaces), !label.isEmpty else { return nil }
        switch label {
        case "other", "asl": return nil
        case "zh-hk": return "yue"
        case "no": return "nb"
        default: return label
        }
    }

    /// Whether a letter carries about as much as a short word: Han, kana and Hangul.
    static func isDense(_ letter: Character) -> Bool {
        guard let value = letter.unicodeScalars.first?.value else { return false }
        return (0x3040 ... 0x30FF).contains(value) || (0x3400 ... 0x9FFF).contains(value)
            || (0xAC00 ... 0xD7AF).contains(value) || (0x20000 ... 0x2FFFF).contains(value)
    }

    /// Whether a letter belongs to a writing without spaces between words: Japanese, Chinese, Thai, Lao, Burmese and
    /// Khmer.
    static func isUnspaced(_ letter: Character) -> Bool {
        guard let value = letter.unicodeScalars.first?.value else { return false }
        return (0x3040 ... 0x30FF).contains(value) || (0x3400 ... 0x9FFF).contains(value)
            || (0x0E00 ... 0x0EFF).contains(value) || (0x1000 ... 0x109F).contains(value) || (0x1780 ... 0x17FF).contains(value)
            || (0x20000 ... 0x2FFFF).contains(value)
    }

    /// How long a text takes to read, counted in letters: a space takes half of one, and a letter of Japanese, Chinese or
    /// Korean says about as much as two and a half.
    static func effort(of text: String) -> Double {
        text.reduce(0) { $0 + ($1.isWhitespace ? 0.5 : isDense($1) ? 2.6 : 1) }
    }

    public static func code(of identifier: String) -> String {
        identifier.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? identifier
    }

    /// Whether a piece of speech holds something to read: two letters or digits at least, since an engine that hears
    /// noise writes a lone full stop.
    public static func isReadable(_ text: String) -> Bool {
        var count = 0
        for character in text where character.isLetter || character.isNumber {
            count += 1
            if count == 2 { return true }
        }
        return false
    }
}
