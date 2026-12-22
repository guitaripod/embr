import Foundation

/// Decides what stands on the picture at a moment: which page of which line, and how much of it has been said.
public nonisolated struct SubtitleStage: Sendable {
    /// One line's page on the picture.
    public struct Block: Sendable, Equatable {
        public let line: Int
        public let rows: [String]
        /// How much of the page has been said, 0 to 1.
        public let said: Double

        public init(line: Int, rows: [String], said: Double) {
            self.line = line
            self.rows = rows
            self.said = said
        }

        /// The page for a reader who sees it whole from its first word on.
        public var whole: Block { Block(line: line, rows: rows, said: 1) }

        /// The page with `said` at the end of the word being said, or of the letter where words have no spaces between
        /// them, so it changes only when another one lights up.
        public var byWord: Block {
            let letters = rows.reduce(0) { $0 + $1.count }
            guard letters > 0 else { return self }
            var left = Int((said * Double(letters)).rounded(.up)), lit = 0
            for row in rows where left > 0 {
                lit += Self.litLetters(of: row, said: left)
                left -= row.count
            }
            return Block(line: line, rows: rows, said: Double(lit) / Double(letters))
        }

        private static func litLetters(of row: String, said: Int) -> Int {
            guard said < row.count, !row.contains(where: SpokenLanguage.isUnspaced) else { return min(said, row.count) }
            let reached = row.index(row.startIndex, offsetBy: said)
            return row.distance(from: row.startIndex, to: row[reached...].firstIndex(where: \.isWhitespace) ?? row.endIndex)
        }
    }

    private static let leadIn = 0.15
    /// Pages are kept for the lines a viewer can still see or come back to in a moment.
    private static let pageLimit = 60

    private var pages: [Int: (line: SpokenLine, set: [SubtitlePage])] = [:]
    private var order: [Int] = []

    public init() {}

    /// Forgets the pages, whose breaks hold for one width and one type size.
    public mutating func removeAll() {
        pages = [:]
        order = []
    }

    /// The blocks to draw at `time`, the older one first and no more than `rowLimit` rows in all, where the newest line
    /// always keeps its own.
    public mutating func blocks(of ledger: SpokenLedger, at time: Double, setting typesetter: SubtitleTypesetter, rowLimit: Int, writing text: (SpokenLine) -> String) -> [Block] {
        let moment = time + Self.leadIn
        var blocks: [Block] = [], left = rowLimit
        for line in ledger.shown(at: moment).reversed() {
            guard let page = page(of: line, in: ledger.language, at: moment, setting: typesetter, writing: text), blocks.isEmpty || page.rows.count <= left else { break }
            let length = page.to - page.from
            blocks.insert(Block(line: line.id, rows: page.rows, said: length > 0 ? min(1, max(0, (moment - page.from) / length)) : 1), at: 0)
            left -= page.rows.count
        }
        return blocks
    }

    private mutating func page(of line: SpokenLine, in language: String?, at time: Double, setting typesetter: SubtitleTypesetter, writing text: (SpokenLine) -> String) -> SubtitlePage? {
        let kept = pages[line.id].flatMap { $0.line == line ? $0.set : nil }
        let set = kept ?? typeset(line, in: language, with: typesetter, writing: text)
        return set.last { $0.from <= time } ?? set.first
    }

    /// A line that came in time turns its pages as the words are said. A late one turns them at the pace of a reader.
    private mutating func typeset(_ line: SpokenLine, in language: String?, with typesetter: SubtitleTypesetter, writing text: (SpokenLine) -> String) -> [SubtitlePage] {
        let from = line.shownFrom
        let to = from > line.from ? max(line.to, from + line.readingTime(in: language)) : line.to
        let set = typesetter.pages(of: text(line), from: from, to: to)
        if pages.updateValue((line, set), forKey: line.id) == nil { order.append(line.id) }
        if order.count > Self.pageLimit { pages[order.removeFirst()] = nil }
        return set
    }
}
