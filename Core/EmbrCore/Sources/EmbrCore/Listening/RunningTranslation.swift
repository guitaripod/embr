import Foundation

/// Keeps a translation reading on across clauses. A clause translated alone loses the sentence it belongs to, so the
/// whole sentence so far is translated each time and only what is new since the last line is shown, found by the last
/// three words both versions share. When they share none, the clause is translated on its own.
public struct RunningTranslation: Sendable {
    private static let overlap = 3
    private static let lookBack = 5
    private static let sentenceLimit = 260

    private let joiner: String
    private var source = ""
    private var shown: [String] = []

    /// `joiner` stands between two words of the spoken language, as in `SteadyCutter`.
    public init(joiner: String) {
        self.joiner = joiner
    }

    /// The sentence so far with `clause` at its end, to translate as a whole.
    public func sentence(with clause: String) -> String {
        source.isEmpty ? clause : source + joiner + clause
    }

    /// The part of a new translation of the whole sentence that has not been shown, or nil when it reads too
    /// differently from what was shown to tell.
    public func unseen(of translation: String) -> String? {
        guard !shown.isEmpty else { return translation }
        let words = Self.words(translation)
        let old = shown.map(Self.plain), new = words.map(Self.plain)
        for end in stride(from: old.count, to: max(Self.overlap - 1, old.count - Self.lookBack), by: -1) {
            let block = Array(old[(end - Self.overlap) ..< end])
            guard new.count >= Self.overlap,
                  let stop = (Self.overlap ... new.count).last(where: { Array(new[($0 - Self.overlap) ..< $0]) == block }) else { continue }
            return stop < words.count ? words[stop...].joined(separator: " ") : nil
        }
        return nil
    }

    /// Notes that `clause` was shown, with the translation of the whole sentence it was cut from. A sentence end starts
    /// afresh, and so does a sentence that has grown too long to translate again and again.
    public mutating func add(_ clause: String, translation: String) {
        source = sentence(with: clause)
        shown = Self.words(translation)
        if SteadyCutter.ends(clause, in: SteadyCutter.sentenceEnds) || source.count > Self.sentenceLimit { reset() }
    }

    public mutating func reset() {
        source = ""
        shown = []
    }

    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    private static func plain(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    }
}
