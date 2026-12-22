import Foundation

/// One line of what a streamer said, as a viewer reads it. Times are seconds on the stream's own clock: the program
/// date (seconds since 1970) on a live stream and on its running recording, the position in the video on a past one.
public struct SpokenLine: Sendable, Equatable, Identifiable {
    /// What a line says in another language.
    public struct Translation: Sendable, Equatable {
        public let text: String
        /// The language's identifier, such as "en".
        public let language: String

        public init(_ text: String, in language: String) {
            self.text = text
            self.language = language
        }
    }

    public let id: Int
    public let from: Double
    public let to: Double
    /// The words in the language they were said in.
    public let spoken: String
    /// The same in the language the viewer read when they were said, or in the one they went over to since; nil when
    /// they read the words as they were spoken.
    public let translation: Translation?
    /// Where the picture was when the line was ready to be read, or nil when it had not begun.
    public let ready: Double?

    public init(id: Int, from: Double, to: Double, spoken: String, translation: Translation?, ready: Double? = nil) {
        self.id = id
        self.from = from
        self.to = to
        self.spoken = spoken
        self.translation = translation
        self.ready = ready
    }

    /// The words for a viewer who reads `language`: as they were spoken for nil, and while the line has not been put into
    /// that language.
    public func text(in language: String?) -> String {
        translation.flatMap { $0.language == language ? $0.text : nil } ?? spoken
    }

    /// How many seconds before the viewer heard its first word the line was there; negative for a late one.
    public var lead: Double? { ready.map { from - $0 } }

    /// When the line first came on screen: with its first word, or as soon as it was ready.
    public var shownFrom: Double { max(from, ready ?? from) }

    /// How long someone who reads `language` needs for the line, nil being the words as they were spoken.
    public func readingTime(in language: String?) -> Double { max(1.3, 0.5 + SpokenLanguage.effort(of: text(in: language)) / 17) }

    /// The least time they need with the line before another may take its place.
    func shortestReading(in language: String?) -> Double { readingTime(in: language) * 0.7 }

    /// When the line has been up that long.
    func readUntil(in language: String?) -> Double { shownFrom + shortestReading(in: language) }

    /// When the line may go: after it was said and after it was read.
    public func shownUntil(in language: String?) -> Double { max(to + Self.afterglow, shownFrom + readingTime(in: language)) }

    private static let afterglow = 0.6
}

/// What was said on a stream since the page began to listen, oldest first, held in memory only and bounded.
public struct SpokenLedger: Sendable, Equatable {
    /// About three hours of a streamer who never stops talking.
    public static let limit = 3000
    public private(set) var lines: [SpokenLine] = []
    /// The language the viewer reads the lines in, nil for the words as they were spoken. A line stays up for as long as
    /// that takes.
    public var language: String?
    private var nextID = 0

    public init() {}

    @discardableResult
    public mutating func add(from: Double, to: Double, spoken: String, translation: SpokenLine.Translation?, ready: Double? = nil) -> SpokenLine {
        let line = SpokenLine(id: nextID, from: from, to: to, spoken: spoken, translation: translation, ready: ready)
        nextID += 1
        lines.insert(line, at: place(after: from))
        if lines.count > Self.limit { lines.removeFirst(lines.count - Self.limit) }
        return line
    }

    /// Moves a line to when it was really said, which is known a little after the line itself.
    public mutating func move(_ line: SpokenLine, from: Double, to: Double) {
        guard let place = lines.firstIndex(where: { $0.id == line.id }) else { return }
        let old = lines.remove(at: place)
        lines.insert(SpokenLine(id: old.id, from: from, to: to, spoken: old.spoken, translation: old.translation, ready: old.ready), at: self.place(after: from))
    }

    /// Puts a line into another language than it was read in when it was said.
    public mutating func retell(_ id: SpokenLine.ID, as translation: SpokenLine.Translation) {
        guard let place = lines.lastIndex(where: { $0.id == id }) else { return }
        let line = lines[place]
        lines[place] = SpokenLine(id: line.id, from: line.from, to: line.to, spoken: line.spoken, translation: translation, ready: line.ready)
    }

    /// Whether the ledger already holds what was said at `time`, so a stretch listened to twice (the viewer went back,
    /// or the page began again) is written down once.
    public func covers(_ time: Double) -> Bool {
        let place = place(after: time + Self.sameMoment)
        return place > 0 && time <= lines[place - 1].to + Self.sameMoment
    }

    /// The lines to read at a moment of the stream, the older one first. A line takes the place of the one before it,
    /// which stays above it only while a reader cannot have finished it: lines that come late come close together.
    public func shown(at time: Double) -> ArraySlice<SpokenLine> {
        let end = place(after: time)
        guard let newest = lines[..<end].last else { return [] }
        let older = end > 1 ? lines[end - 2] : nil
        guard let older, older.readUntil(in: language) > newest.shownFrom else {
            return newest.shownUntil(in: language) > time ? lines[end - 1 ..< end] : []
        }
        let isRead = older.readUntil(in: language)
        guard max(newest.shownUntil(in: language), isRead + newest.shortestReading(in: language)) > time else { return [] }
        return lines[(isRead > time ? end - 2 : end - 1) ..< end]
    }

    /// The line being said at `time`, or the last one said before it.
    public func line(at time: Double) -> SpokenLine? {
        let place = place(after: time)
        return place > 0 ? lines[place - 1] : nil
    }

    /// Every line that begins at `time` or before.
    public func lines(until time: Double) -> ArraySlice<SpokenLine> { lines[..<place(after: time)] }

    /// Forgets when each line came, for a viewer who goes back to where they are all there already.
    public mutating func forgetArrivals() {
        lines = lines.map { SpokenLine(id: $0.id, from: $0.from, to: $0.to, spoken: $0.spoken, translation: $0.translation) }
    }

    public mutating func removeAll() {
        lines = []
    }

    /// Takes back every line said at `time` or later.
    public mutating func removeLines(from time: Double) {
        lines.removeAll { $0.from >= time }
    }

    private static let sameMoment = 0.3

    /// How many lines begin at `time` or before.
    private func place(after time: Double) -> Int {
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].from <= time { low = middle + 1 } else { high = middle }
        }
        return low
    }
}
