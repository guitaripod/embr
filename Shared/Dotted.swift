import Foundation

extension Sequence where Element == String {
    /// Facts about one thing with a dot between them, as in "@lumenfox · Partner". A line that has to end among them ends
    /// after a dot, so that none ever leads the next one, and a number stays beside what it counts.
    var dotted: String { map(\.holdingNumbers).joined(separator: "\u{00A0}· ") }
}

extension String {
    /// The same words with every number held on one line with the words beside it, so that no line ends in "for 40" and
    /// leaves "min." to the next. What is held together stays short enough to find room on any line.
    var holdingNumbers: String {
        let words = split(separator: " ", omittingEmptySubsequences: false)
        guard var text = words.first.map(String.init) else { return self }
        var held = text.count
        for (before, word) in zip(words, words.dropFirst()) {
            let longer = held + 1 + word.count
            let joins = before != "·" && (Self.isNumeric(before) || Self.isNumeric(word)) && longer <= 20
            text += (joins ? "\u{00A0}" : " ") + word
            held = joins ? longer : word.count
        }
        return text
    }

    private static func isNumeric(_ word: Substring) -> Bool {
        word.first?.isNumber == true || word.last?.isNumber == true
    }
}
