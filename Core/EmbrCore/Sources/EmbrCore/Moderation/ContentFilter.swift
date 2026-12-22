import Foundation

/// Hides objectionable chat messages before they reach the feed (App Store Guideline 1.2:
/// "a method for filtering objectionable content").
///
/// Two layers combine:
/// - a built-in list of severe slurs and hate terms, matched on whole normalized words so
///   benign words that merely *contain* a term (the "Scunthorpe problem") are never hidden;
/// - the user's own muted keywords/phrases, matched as normalized substrings.
///
/// Normalization folds case, diacritics, and common leetspeak, and a run-collapsing pass
/// catches elongated obfuscation (`niiigger` → the same collapsed form as `nigger`), so the
/// filter resists the usual evasions without a per-message dictionary lookup.
///
/// Writings without spaces between words (Japanese, Chinese, Thai) have no whole words to compare, so a muted word of
/// theirs is found anywhere, and a Korean one at the front of a word, which carries its particles behind it.
public struct ContentFilter: Sendable, Equatable {
    private let wordTerms: Set<String>
    private let collapsedWordTerms: [String: Int]
    private let substringTerms: [String]
    private let unspacedTerms: [String]
    private let koreanTerms: [String]

    public init(userTerms: [String] = [], includeDefaultList: Bool = true) {
        var words = Set<String>()
        if includeDefaultList {
            for term in Self.defaultTerms {
                let normalized = Self.normalize(term)
                if normalized.count >= 3 { words.insert(normalized) }
            }
        }
        var substrings: [String] = [], unspaced: [String] = [], korean: [String] = []
        for term in userTerms {
            if term.contains(where: SpokenLanguage.isUnspaced) {
                let term = term.trimmingCharacters(in: .whitespaces)
                if term.count >= 2 || Self.isWholeWord(term) { unspaced.append(term) }
                continue
            }
            let normalized = Self.normalize(term).trimmingCharacters(in: .whitespaces)
            guard normalized.count >= 2 else { continue }
            // Whole-word matching only sees alphanumeric tokens, so a term carrying any
            // separator (space, dash, period, apostrophe…) could never match a token — route
            // it to substring matching instead, which is what the user intends anyway.
            if normalized.contains(where: { !$0.isLetter && !$0.isNumber }) {
                substrings.append(normalized)
            } else if normalized.contains(where: Self.isKorean) {
                korean.append(normalized)
            } else {
                words.insert(normalized)
            }
        }
        self.wordTerms = words
        var collapsed: [String: Int] = [:]
        for term in words {
            let key = Self.collapseRuns(term)
            collapsed[key] = min(collapsed[key] ?? .max, term.count)
        }
        self.collapsedWordTerms = collapsed
        self.substringTerms = substrings
        self.unspacedTerms = unspaced
        self.koreanTerms = korean
    }

    /// True when this filter would hide anything at all. Callers can skip the work entirely
    /// when it is inert.
    public var isEmpty: Bool { wordTerms.isEmpty && substringTerms.isEmpty && unspacedTerms.isEmpty && koreanTerms.isEmpty }

    /// Whether the given message text should be hidden from the feed.
    public func shouldHide(_ text: String) -> Bool {
        guard !isEmpty, !text.isEmpty else { return false }
        if unspacedTerms.contains(where: { text.range(of: $0, options: Self.loosely) != nil }) { return true }
        let folded = Self.fold(text)
        if !substringTerms.isEmpty {
            let normalized = Self.readingSigns(in: folded)
            if substringTerms.contains(where: { normalized.range(of: $0) != nil }) { return true }
        }
        guard !wordTerms.isEmpty || !koreanTerms.isEmpty else { return false }
        return Self.words(of: folded).contains(where: isHidden)
    }

    /// Whether a word is a term, or one drawn out ("coooon"). A drawn-out word is at least as long as the term, so a
    /// shorter, benign one that collapses onto its shape ("con" onto "coon") stays.
    private func isHidden(_ word: String) -> Bool {
        if wordTerms.contains(word) || koreanTerms.contains(where: word.hasPrefix) { return true }
        return collapsedWordTerms[Self.collapseRuns(word)].map { word.count >= $0 } ?? false
    }

    /// The text with every word this filter hides written as `mask`, for speech that is written down as it is said and
    /// cannot be left out whole. A word counts only when it is spelled as a term is, since a speech engine writes no
    /// disguised spellings.
    public func masking(_ text: String, with mask: String = "•••") -> String {
        guard !isEmpty else { return text }
        let ranges = Self.wordRanges(in: text)
        let words = ranges.map { Self.normalize(String(text[$0])) }
        var hidden = Set(words.indices.filter { index in wordTerms.contains(words[index]) || koreanTerms.contains(where: words[index].hasPrefix) })
        for phrase in substringTerms {
            let parts = Self.tokenize(phrase).map(String.init)
            guard !parts.isEmpty, words.count >= parts.count else { continue }
            for start in 0 ... words.count - parts.count where Array(words[start ..< start + parts.count]) == parts {
                hidden.formUnion(start ..< start + parts.count)
            }
        }
        let covered = hidden.map { ranges[$0] } + unspacedTerms.flatMap { Self.ranges(of: $0, in: text) }
        guard !covered.isEmpty else { return text }
        var result = "", reached = text.startIndex
        for range in covered.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.upperBound > reached {
            if range.lowerBound >= reached { result += text[reached ..< range.lowerBound] + mask }
            reached = range.upperBound
        }
        return result + text[reached...]
    }

    private static let loosely: String.CompareOptions = [.caseInsensitive, .widthInsensitive]

    private static func ranges(of term: String, in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = [], start = text.startIndex
        while let found = text.range(of: term, options: loosely, range: start ..< text.endIndex) {
            ranges.append(found)
            start = found.upperBound
        }
        return ranges
    }

    /// Whether one letter is a word of its own, as a Chinese character can be ("草", how Japanese chats laugh).
    private static func isWholeWord(_ term: String) -> Bool {
        term.unicodeScalars.first?.properties.isIdeographic == true
    }

    private static func isKorean(_ letter: Character) -> Bool {
        letter.unicodeScalars.first.map { (0xAC00 ... 0xD7AF).contains($0.value) } ?? false
    }

    private static func wordRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = [], start: String.Index?
        for index in text.indices {
            if text[index].isLetter || text[index].isNumber {
                start = start ?? index
            } else if let begun = start {
                ranges.append(begun ..< index)
                start = nil
            }
        }
        if let start { ranges.append(start ..< text.endIndex) }
        return ranges
    }

    private static func normalize(_ text: String) -> String {
        readingSigns(in: fold(text))
    }

    private static func fold(_ text: String) -> String {
        spellingOutLetters(text.folding(options: .diacriticInsensitive, locale: nil).lowercased())
    }

    /// Writes digits and signs as the letters they stand for in disguised words.
    private static func readingSigns<S: StringProtocol>(in folded: S) -> String {
        var result = ""
        result.reserveCapacity(folded.count)
        for character in folded {
            result.append(leetMap[character] ?? character)
        }
        return result
    }

    /// The words of a folded text. A sign that can stand for a letter may just as well be one ("n!ce!"), so a word with
    /// any is read three ways: with all of them as letters, without those around it, and split at each.
    private static func words(of folded: String) -> [String] {
        var words: [String] = []
        for chunk in folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber && !isSign($0) }) {
            words.append(readingSigns(in: chunk))
            guard chunk.contains(where: isSign) else { continue }
            let parts = chunk.split(whereSeparator: isSign)
            guard let first = parts.first, let last = parts.last else { continue }
            words.append(readingSigns(in: chunk[first.startIndex ..< last.endIndex]))
            words += parts.map { readingSigns(in: $0) }
        }
        return words
    }

    private static func isSign(_ character: Character) -> Bool {
        !character.isNumber && leetMap[character] != nil
    }

    /// Spells out the letters diacritic folding leaves alone (ø, æ, ð, þ, ß), so a Danish, Norwegian or Icelandic
    /// word matches its ASCII spelling the way é already matches e.
    static func spellingOutLetters(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for character in text {
            switch character {
            case "ø": result.append("o")
            case "æ": result.append("ae")
            case "ð": result.append("d")
            case "þ": result.append("th")
            case "ß": result.append("ss")
            default: result.append(character)
            }
        }
        return result
    }

    private static func tokenize(_ normalized: String) -> [Substring] {
        normalized.split { !$0.isLetter && !$0.isNumber }
    }

    /// Collapses any run of the same character to a single one so elongated spellings match
    /// their base term. Applied to both terms and tokens, so double letters in a term (e.g.
    /// the two Gs in a slur) collapse symmetrically and still match.
    private static func collapseRuns<S: StringProtocol>(_ value: S) -> String {
        var result = ""
        result.reserveCapacity(value.count)
        var previous: Character?
        for character in value where character != previous {
            result.append(character)
            previous = character
        }
        return result
    }

    private static let leetMap: [Character: Character] = [
        "0": "o", "1": "i", "!": "i", "|": "i",
        "3": "e", "4": "a", "@": "a", "5": "s",
        "$": "s", "7": "t", "+": "t", "8": "b",
        "9": "g", "6": "g",
    ]

    /// Severe, unambiguous slurs and hate terms. Kept deliberately conservative and
    /// whole-word matched to avoid hiding legitimate speech; users layer their own muted
    /// words on top. Elongation and leetspeak variants are handled by normalization.
    static let defaultTerms: [String] = [
        "nigger", "nigga", "niggers", "faggot", "faggots", "fag", "fags",
        "retard", "retards", "retarded", "chink", "chinks", "spic", "spics",
        "kike", "kikes", "wetback", "wetbacks", "coon", "coons", "gook", "gooks",
        "tranny", "trannies", "dyke", "dykes", "cunt", "cunts",
        "beaner", "beaners", "raghead", "sandnigger", "kanker",
        "kys", "rapist", "pedophile", "pedo", "molester",
    ]
}
