import Foundation

extension Sequence where Element == String {
    /// Facts about one thing with a dot between them, as in "@lumenfox · Partner". A line that has to end among them ends
    /// after a dot, so that none ever leads the next one, and a number stays beside what it counts.
    var dotted: String { map(\.holdingNumbers).joined(separator: "\u{00A0}· ") }

    /// Whole sentences one after another, a space between them except behind a Japanese or Chinese full stop, which brings
    /// its own.
    var sentences: String {
        reduce(into: "") { text, next in
            if let end = text.last, !"。！？」』）".contains(end) { text += " " }
            text += next
        }
    }
}

extension String {
    /// The same words with every number held on one line with what it counts, so that no line ends in "for 40" and leaves
    /// "min." to the next, and with the word before it where that keeps the whole short or no word comes after. What is held
    /// together stays short enough to find room on any line, and words held already are taken as they are.
    var holdingNumbers: String {
        let longestHeld = 19
        var runs = split(separator: " ", omittingEmptySubsequences: false)
            .map { $0.split(separator: "\u{00A0}", omittingEmptySubsequences: false) }
        func length(_ run: [Substring]) -> Int { run.reduce(run.count - 1) { $0 + $1.count } }
        func join(_ place: Int) { runs[place] += runs.remove(at: place + 1) }
        var place = 0
        while place + 1 < runs.count {
            let number = runs[place][runs[place].count - 1]
            let counts = Self.isNumeric(number) && !number.hasSuffix(",") && !number.hasSuffix("·")
            if counts, length(runs[place]) + 1 + length(runs[place + 1]) <= longestHeld { join(place) } else { place += 1 }
        }
        place = 0
        while place + 1 < runs.count {
            let next = runs[place + 1]
            let leads = Self.isNumeric(next[0]) && !runs[place][runs[place].count - 1].hasSuffix("·")
            if leads, length(runs[place]) + 1 + length(next) <= (next.count > 1 ? 14 : longestHeld) { join(place) } else { place += 1 }
        }
        return runs.map { $0.joined(separator: "\u{00A0}") }.joined(separator: " ")
    }

    private static func isNumeric(_ word: Substring) -> Bool {
        word.first?.isNumber == true || word.last?.isNumber == true
    }
}
