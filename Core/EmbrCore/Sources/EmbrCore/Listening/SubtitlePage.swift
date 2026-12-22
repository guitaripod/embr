import Foundation

/// As much of a line as fits on the picture at once, broken into rows, and when it is said.
public nonisolated struct SubtitlePage: Sendable, Equatable {
    public let rows: [String]
    public let from: Double
    public let to: Double

    public init(rows: [String], from: Double, to: Double) {
        self.rows = rows
        self.from = from
        self.to = to
    }
}

/// Breaks what is said into pages of a few rows, the way films are subtitled: rows of about the same length, a page
/// ending at a comma or a full stop where one is near, and never a row that starts with one.
public nonisolated struct SubtitleTypesetter {
    /// A piece no row is broken inside of: a word, with the marks that belong to it.
    private struct Piece {
        let text: String
        /// Whether a space stands before it when it does not begin a row.
        let isSpaced: Bool
        let width: Double
        let weight: Double
        let endsClause: Bool
    }

    private let width: Double
    private let rows: Int
    private let measure: (String) -> Double

    /// How much of a page's share of the line a break may move to end the page at a comma or a full stop.
    private static let clausePull = 0.28
    private static let clauseEnds: Set<Character> = [",", ";", ":", ".", "?", "!", "…", "、", "，", "。", "？", "！", "।", "؟", "،", "—"]

    /// `measure` tells how wide a piece of text is drawn; `width` is the widest a row may be.
    public init(width: Double, rows: Int, measure: @escaping (String) -> Double) {
        self.width = width
        self.rows = max(1, rows)
        self.measure = measure
    }

    /// The pages of `text`, said between `from` and `to`, each with its share of that time.
    public func pages(of text: String, from: Double, to: Double) -> [SubtitlePage] {
        let pieces = pieces(of: text)
        guard !pieces.isEmpty else { return [] }
        let space = measure(" ")
        let breaks = pageBreaks(pieces, space: space)
        let total = pieces.reduce(0) { $0 + $1.weight }
        var pages: [SubtitlePage] = [], said = 0.0, start = 0
        for end in breaks + [pieces.count] {
            let part = pieces[start ..< end]
            let weight = part.reduce(0) { $0 + $1.weight }
            pages.append(SubtitlePage(
                rows: balancedRows(part, space: space),
                from: from + (to - from) * said / total, to: from + (to - from) * (said + weight) / total
            ))
            said += weight
            start = end
        }
        return pages
    }

    /// Where new pages begin: as few pages as hold the text, of about the same length.
    private func pageBreaks(_ pieces: [Piece], space: Double) -> [Int] {
        var count = (rowCount(pieces[...], within: width, space: space) + rows - 1) / rows
        while count <= pieces.count {
            if let breaks = pageBreaks(pieces, into: count, space: space) { return breaks }
            count += 1
        }
        return []
    }

    private func pageBreaks(_ pieces: [Piece], into count: Int, space: Double) -> [Int]? {
        var breaks: [Int] = [], start = 0
        for left in stride(from: count, to: 1, by: -1) {
            let rest = pieces[start...]
            let target = rest.reduce(0) { $0 + $1.weight } / Double(left)
            var best: (place: Int, cost: Double)?, weight = 0.0
            for place in start + 1 ..< pieces.count {
                weight += pieces[place - 1].weight
                guard rowCount(pieces[start ..< place], within: width, space: space) <= rows else { break }
                guard rowCount(pieces[place...], within: width, space: space) <= rows * (left - 1) else { continue }
                let cost = abs(weight - target) / target - (pieces[place - 1].endsClause ? Self.clausePull : 0)
                if best.map({ cost < $0.cost }) ?? true { best = (place, cost) }
            }
            guard let best else { return nil }
            breaks.append(best.place)
            start = best.place
        }
        return breaks
    }

    /// The rows of one page, no more than the fewest it needs and as even as they can be.
    private func balancedRows(_ pieces: ArraySlice<Piece>, space: Double) -> [String] {
        let count = rowCount(pieces, within: width, space: space)
        var low = pieces.map(\.width).max() ?? 0, high = max(width, low)
        if count > 1 {
            for _ in 0 ..< 12 {
                let middle = (low + high) / 2
                if rowCount(pieces, within: middle, space: space) <= count { high = middle } else { low = middle }
            }
        }
        return filled(pieces, within: high, space: space)
    }

    private func rowCount(_ pieces: ArraySlice<Piece>, within width: Double, space: Double) -> Int {
        var count = 0, used = 0.0
        for piece in pieces {
            let added = (piece.isSpaced ? space : 0) + piece.width
            if count == 0 || used + added > width + 0.01 {
                count += 1
                used = piece.width
            } else {
                used += added
            }
        }
        return count
    }

    private func filled(_ pieces: ArraySlice<Piece>, within width: Double, space: Double) -> [String] {
        var rows: [String] = [], used = 0.0
        for piece in pieces {
            let added = (piece.isSpaced ? space : 0) + piece.width
            if rows.isEmpty || used + added > width + 0.01 {
                rows.append(piece.text)
                used = piece.width
            } else {
                rows[rows.count - 1] += (piece.isSpaced ? " " : "") + piece.text
                used += added
            }
        }
        return rows
    }

    private func pieces(of text: String) -> [Piece] {
        text.split(whereSeparator: \.isWhitespace).flatMap { word -> [Piece] in
            let parts = Self.parts(of: String(word), fitting: width, measure: measure)
            return parts.enumerated().map { index, part in
                Piece(
                    text: part, isSpaced: index == 0, width: measure(part), weight: SpokenLanguage.effort(of: part) + (index == 0 ? 0.5 : 0),
                    endsClause: part.last.map(Self.clauseEnds.contains) ?? false
                )
            }
        }
    }

    /// The parts a row may be broken between inside a run of letters without spaces: words in Japanese, Chinese and
    /// Thai, and single letters of a word too long for a row.
    private static func parts(of run: String, fitting width: Double, measure: (String) -> Double) -> [String] {
        guard run.contains(where: SpokenLanguage.isUnspaced) else {
            return measure(run) <= width ? [run] : run.map(String.init)
        }
        var parts: [String] = []
        for word in wordsWithoutSpaces(run) {
            if let first = word.first, !parts.isEmpty, clings(first) || word.allSatisfy({ !$0.isLetter && !$0.isNumber }) {
                parts[parts.count - 1] += word
            } else {
                parts.append(word)
            }
        }
        return parts
    }

    /// Whether a mark may not begin a row: small kana, the long vowel mark and closing marks.
    private static func clings(_ letter: Character) -> Bool {
        "ぁぃぅぇぉっゃゅょァィゥェォッャュョーゝゞ々」』）】〉》".contains(letter) || clauseEnds.contains(letter)
    }

    private static func wordsWithoutSpaces(_ run: String) -> [String] {
        #if canImport(Darwin)
        var words: [String] = [], reached = run.startIndex
        run.enumerateSubstrings(in: run.startIndex ..< run.endIndex, options: .byWords) { word, range, _, _ in
            if range.lowerBound > reached { words.append(String(run[reached ..< range.lowerBound])) }
            if let word { words.append(word) }
            reached = range.upperBound
        }
        if reached < run.endIndex { words.append(String(run[reached...])) }
        return words
        #else
        return run.map(String.init)
        #endif
    }
}
