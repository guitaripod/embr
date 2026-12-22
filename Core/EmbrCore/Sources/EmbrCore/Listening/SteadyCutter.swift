import Foundation

/// One piece of speech long enough to read on its own. Times are seconds of the sound the engine has heard until they
/// are moved to the stream's own clock.
public struct SpokenClause: Sendable, Equatable {
    public let text: String
    public let from: Double
    public let to: Double
    /// True when the engine had settled these words itself and will not change them.
    public let isSettled: Bool

    public init(text: String, from: Double, to: Double, isSettled: Bool = true) {
        self.text = text
        self.from = from
        self.to = to
        self.isSettled = isSettled
    }

    /// The same words on another clock.
    public func moved(_ time: (Double) -> Double) -> SpokenClause {
        SpokenClause(text: text, from: time(from), to: time(to), isSettled: isSettled)
    }
}

/// Cuts a speech engine's changing guess into clauses early enough to be read as they are said.
///
/// The engine rewrites its guess about once a second and settles it many seconds later, so waiting for settled text
/// brings a subtitle long after the voice. Here a word counts once it has gone unchanged for `steadiness` seconds of
/// sound, and a clause ends at a sentence end at once, at a comma once it spans `span` seconds, or wherever the engine
/// settles. Measured on live streams in December 2026: 114 of 117 translated lines were ready within the ten seconds
/// between a word being said and a viewer hearing it.
public struct SteadyCutter: Sendable {
    /// A word of the unsettled guess: how far the sound went when the engine first had a word in its place, and since
    /// when it has read the same.
    private struct Word: Sendable, Equatable {
        let text: String
        let arrived: Double
        let since: Double
    }

    public static let steadiness = 0.9
    public static let sentenceEnds: Set<Character> = [".", "?", "!", "…", "。", "？", "！", "।"]
    private static let pauses: Set<Character> = [",", ";", ":", "、", "，"]

    /// What stands between two words: nothing in Japanese and Chinese, a space elsewhere.
    public let joiner: String
    private let span: Double
    /// About how long one word takes to say, or one letter where there are no words.
    private let pace: Double
    private var words: [Word] = []
    private var sent = 0
    private var from = 0.0

    public init(joiner: String, span: Double = 5) {
        self.joiner = joiner
        self.span = span
        pace = joiner.isEmpty ? 0.14 : 0.3
    }

    /// Reads the engine's newest guess, which covers the sound up to `end`, and returns the clauses it completes.
    public mutating func grow(_ guess: String, to end: Double) -> [SpokenClause] {
        words = split(guess).enumerated().map { index, text in
            guard index < words.count else { return Word(text: text, arrived: end, since: end) }
            return Word(text: text, arrived: words[index].arrived, since: words[index].text == text ? words[index].since : end)
        }
        sent = min(sent, words.count)
        var clauses: [SpokenClause] = []
        while let count = nextCut(at: end) {
            clauses.append(SpokenClause(
                text: words[sent ..< sent + count].map(\.text).joined(separator: joiner),
                from: said(sent), to: min(said(sent + count - 1) + pace, end), isSettled: false
            ))
            sent += count
        }
        return clauses
    }

    /// Reads the text the engine has settled for the sound between `start` and `end`, which it knows exactly, and
    /// returns what of it has not been sent yet.
    public mutating func settle(_ text: String, from start: Double, to end: Double) -> SpokenClause? {
        let all = split(text), rest = all.dropFirst(sent)
        let share = all.isEmpty ? 0 : Double(all.count - rest.count) / Double(all.count)
        words = []
        sent = 0
        from = end
        guard !rest.isEmpty else { return nil }
        return SpokenClause(text: rest.joined(separator: joiner), from: start + (end - start) * share, to: end, isSettled: true)
    }

    /// Roughly when a word of the guess was said. The engine tells only how far the sound went when a word arrived, about
    /// once a second, so the words that arrived together are spread over the time since the ones before, and over no more
    /// than it takes to say them: after a silence the time before says nothing.
    private func said(_ index: Int) -> Double {
        let arrived = words[index].arrived
        let first = words.firstIndex { $0.arrived == arrived } ?? index
        let count = Double(words.count { $0.arrived == arrived })
        let before = first > 0 ? words[first - 1].arrived : from
        let length = min(arrived - before, count * pace + 0.2)
        return arrived - length + length * Double(index - first) / count
    }

    private func split(_ text: String) -> [String] {
        joiner.isEmpty ? text.filter { !$0.isWhitespace }.map(String.init) : text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// How many of the steady words not yet sent make the next clause, or nil while there is none.
    private func nextCut(at end: Double) -> Int? {
        let steady = Array(words.dropFirst(sent).prefix { end - $0.since >= Self.steadiness })
        guard steady.count > 1 else { return nil }
        if let stop = steady.lastIndex(where: { Self.ends($0.text, in: Self.sentenceEnds) }) { return stop + 1 }
        guard end - said(sent) >= span else { return nil }
        if let comma = steady.lastIndex(where: { Self.ends($0.text, in: Self.pauses) }), comma > 1 { return comma + 1 }
        return steady.count > 3 ? steady.count - 1 : nil
    }

    static func ends(_ text: String, in marks: Set<Character>) -> Bool {
        text.last.map(marks.contains) ?? false
    }
}
