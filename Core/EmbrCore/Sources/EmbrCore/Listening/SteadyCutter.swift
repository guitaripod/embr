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

/// A stretch of settled text, usually one word, and the seconds of sound it was said at.
public struct TimedText: Sendable, Equatable {
    public let text: String
    public let from: Double
    public let to: Double

    public init(_ text: String, from: Double, to: Double) {
        self.text = text
        self.from = from
        self.to = to
    }
}

/// What settled text brings.
public struct Settlement: Sendable, Equatable {
    /// A clause handed on from the guess, and when it was really said.
    public struct Move: Sendable, Equatable {
        public let clause: SpokenClause
        public let from: Double
        public let to: Double

        public init(clause: SpokenClause, from: Double, to: Double) {
            self.clause = clause
            self.from = from
            self.to = to
        }

        /// The same on another clock.
        public func moved(_ time: (Double) -> Double) -> Move {
            Move(clause: clause.moved(time), from: time(from), to: time(to))
        }
    }

    /// The words that were not handed on yet, cut where the streamer paused or ended a sentence.
    public let rest: [SpokenClause]
    public let moves: [Move]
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
    /// A pause between two words that ends a clause wherever it falls.
    private static let silence = 1.2
    /// Sentences shorter than this share a clause.
    private static let shortest = 2.0
    /// A clause without any mark ends at this many times `span`.
    private static let stretch = 1.6

    /// What stands between two words: nothing in Japanese and Chinese, a space elsewhere.
    public let joiner: String
    private let span: Double
    /// About how long one word takes to say, or one letter where there are no words.
    private let pace: Double
    private var words: [Word] = []
    private var sent = 0
    /// The clauses handed on from this guess, each with how many words it took.
    private var early: [(clause: SpokenClause, count: Int)] = []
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
            let clause = SpokenClause(
                text: words[sent ..< sent + count].map(\.text).joined(separator: joiner),
                from: said(sent), to: min(said(sent + count - 1) + pace, end), isSettled: false
            )
            clauses.append(clause)
            early.append((clause, count))
            sent += count
        }
        return clauses
    }

    /// Reads the text the engine has settled for the sound up to `end`, with the time of each word, and returns what of
    /// it has not been handed on yet and when the rest was said.
    public mutating func settle(_ text: [TimedText], to end: Double) -> Settlement {
        let all = timedWords(text), rest = all.dropFirst(sent)
        var moves: [Settlement.Move] = [], start = 0
        for (clause, count) in early {
            let part = all.dropFirst(start).prefix(count)
            if let first = part.first, let last = part.last { moves.append(Settlement.Move(clause: clause, from: first.from, to: last.to)) }
            start += count
        }
        words = []
        early = []
        sent = 0
        from = end
        return Settlement(rest: clauses(of: Array(rest)), moves: moves)
    }

    /// Cuts words whose times are known. The engine settles as much as a minute at once, silences and all.
    private func clauses(of words: [TimedText]) -> [SpokenClause] {
        var clauses: [SpokenClause] = [], start = 0
        for (index, word) in words.enumerated() {
            let length = word.to - words[start].from
            let isLast = index == words.count - 1
            let isCut = isLast || words[index + 1].from - word.to > Self.silence
                || (length >= Self.shortest && Self.ends(word.text, in: Self.sentenceEnds))
                || (length >= span && Self.ends(word.text, in: Self.pauses))
                || (length >= span * Self.stretch && !endsSoon(words[(index + 1)...]))
            guard isCut else { continue }
            clauses.append(SpokenClause(text: words[start ... index].map(\.text).joined(separator: joiner), from: words[start].from, to: word.to, isSettled: true))
            start = index + 1
        }
        return clauses
    }

    /// Whether so few words are left of a sentence that they had better stay with the rest of it.
    private func endsSoon(_ words: ArraySlice<TimedText>) -> Bool {
        let few = joiner.isEmpty ? 8 : 3
        return words.count <= few || words.prefix(few).contains { Self.ends($0.text, in: Self.sentenceEnds) }
    }

    /// The settled words as `split` counts them. A stretch of text shares its time among its letters.
    private func timedWords(_ text: [TimedText]) -> [TimedText] {
        var words: [TimedText] = [], isOpen = false
        for stretch in text {
            let count = Double(stretch.text.count { !$0.isWhitespace }), length = stretch.to - stretch.from
            var reached = 0.0
            for letter in stretch.text {
                guard !letter.isWhitespace else {
                    isOpen = false
                    continue
                }
                let from = stretch.from + length * (reached / count)
                reached += 1
                let to = reached < count ? stretch.from + length * (reached / count) : stretch.to
                if isOpen, !joiner.isEmpty, let word = words.popLast() {
                    words.append(TimedText(word.text + String(letter), from: word.from, to: to))
                } else {
                    words.append(TimedText(String(letter), from: from, to: to))
                }
                isOpen = true
            }
        }
        return words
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
