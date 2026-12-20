import Foundation

/// How closely a piece of text answers a search, strongest last.
public nonisolated enum SearchMatch: Int, Sendable, Comparable, CaseIterable {
    case none
    case someWords
    case contains
    case allWords
    case prefix
    case exact

    public static func < (lhs: SearchMatch, rhs: SearchMatch) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The match as a share of a perfect one, for blending with other signals.
    public var weight: Double {
        switch self {
        case .none: return 0
        case .someWords: return 0.2
        case .contains: return 0.45
        case .allWords: return 0.65
        case .prefix: return 0.8
        case .exact: return 1
        }
    }
}

/// Text folded the way people type a search: case and accents ignored, punctuation read as a space, so "pokemon"
/// finds "Pokémon", "god of war" finds "God of War: Ragnarök" and "godofwar" finds the login `godofwar_jigsaw`.
public nonisolated enum SearchText {
    public static func normalized(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        var result = ""
        result.reserveCapacity(folded.count)
        var pendingSpace = false
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                if pendingSpace, !result.isEmpty { result.append(" ") }
                pendingSpace = false
                result.unicodeScalars.append(scalar)
            } else {
                pendingSpace = true
            }
        }
        return result
    }

    /// The text with every separator removed, the shape a Twitch login has.
    public static func compact(_ text: String) -> String {
        normalized(text).replacingOccurrences(of: " ", with: "")
    }

    public static func match(_ query: String, in text: String) -> SearchMatch {
        let query = normalized(query)
        let text = normalized(text)
        guard !query.isEmpty, !text.isEmpty else { return .none }
        if text == query { return .exact }
        let compactQuery = query.replacingOccurrences(of: " ", with: "")
        let compactText = text.replacingOccurrences(of: " ", with: "")
        if compactText == compactQuery { return .exact }
        if text.hasPrefix(query) || compactText.hasPrefix(compactQuery) { return .prefix }
        let words = text.split(separator: " ")
        let wanted = query.split(separator: " ")
        let found = wanted.filter { part in words.contains { $0.hasPrefix(part) } }.count
        if found == wanted.count { return .allWords }
        if text.contains(query) || compactText.contains(compactQuery) { return .contains }
        return found > 0 ? .someWords : .none
    }

    /// The ranges of `text` the query's words begin, for drawing them in bold; empty when nothing matches.
    public static func highlights(of query: String, in text: String) -> [Range<String.Index>] {
        let words = normalized(query).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let wanted = words.count > 1 ? words + [words.joined()] : words
        var ranges: [Range<String.Index>] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard isWordStart(text, at: index) else {
                index = text.index(after: index)
                continue
            }
            let rest = text[index...]
            let best = wanted
                .compactMap { word in matchedEnd(of: word, in: rest) }
                .max()
            if let best {
                ranges.append(index..<best)
                index = best
            } else {
                index = text.index(after: index)
            }
        }
        return ranges
    }

    private static func isWordStart(_ text: String, at index: String.Index) -> Bool {
        guard normalized(String(text[index])).isEmpty == false else { return false }
        guard index > text.startIndex else { return true }
        let previous = text[text.index(before: index)]
        if normalized(String(previous)).isEmpty { return true }
        return previous.isLowercase && text[index].isUppercase
    }

    /// Where `word` ends when `text` starts with it, comparing folded characters one by one.
    private static func matchedEnd(of word: String, in text: Substring) -> String.Index? {
        var wanted = word[...]
        var index = text.startIndex
        while !wanted.isEmpty {
            guard index < text.endIndex else { return nil }
            let character = normalized(String(text[index]))
            if character.isEmpty { return nil }
            guard wanted.hasPrefix(character) else { return nil }
            wanted = wanted.dropFirst(character.count)
            index = text.index(after: index)
        }
        return index
    }
}
