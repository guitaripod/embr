import Testing

@testable import EmbrCore

@Suite("SpeechCertainty")
struct SpeechCertaintyTests {
    /// Speech of ten letters a second, noted a second at a time.
    private struct Talk {
        var book = SpeechCertainty()
        private(set) var second = 0
        /// How often the verdict changed.
        private(set) var changes = 0

        mutating func say(_ seconds: Int, at certainty: Double) {
            for _ in 0 ..< seconds {
                if book.note(letters: 10, certainty: certainty, from: Double(second)) { changes += 1 }
                second += 1
            }
        }
    }

    /// Settled results of real streams: when each began, its letters and how sure the engine was, without a word of it.
    private typealias Recording = [(from: Double, letters: Int, certainty: Double)]

    /// The verdict's changes over a recording, by when they came.
    private static func verdicts(on recording: Recording) -> [(at: Double, isLost: Bool)] {
        var book = SpeechCertainty(), verdicts: [(at: Double, isLost: Bool)] = []
        for part in recording where book.note(letters: part.letters, certainty: part.certainty, from: part.from) {
            verdicts.append((part.from, book.isLost))
        }
        return verdicts
    }

    @Test("clear speech is never doubted", arguments: [0.45, 0.6, 0.9])
    func keepsRight(certainty: Double) {
        var talk = Talk()
        talk.say(600, at: certainty)
        #expect(!talk.book.isLost && talk.changes == 0 && talk.book.doubtedFrom == nil)
    }

    @Test("nonsense is another language after about ten seconds of it", arguments: [(0.05, 7), (0.2, 11), (0.3, 18)])
    func losesWrong(certainty: Double, seconds: Int) {
        var talk = Talk()
        while !talk.book.isLost, talk.second < 60 { talk.say(1, at: certainty) }
        #expect(abs(talk.second - seconds) <= 2)
        talk.say(200, at: certainty)
        #expect(talk.book.isLost && talk.changes == 1)
        #expect(talk.book.doubtedFrom == 0)
    }

    @Test("a streamer who was understood for a while may mumble for longer")
    func trusts() {
        var talk = Talk()
        talk.say(60, at: 0.8)
        talk.say(18, at: 0.2)
        #expect(!talk.book.isLost)
        #expect(talk.book.doubtedFrom == 72)
        talk.say(6, at: 0.2)
        #expect(talk.book.isLost)
    }

    @Test("the language is found again once the doubt is taken back")
    func findsAgain() {
        var talk = Talk()
        talk.say(30, at: 0.2)
        talk.say(5, at: 0.8)
        #expect(talk.book.isLost)
        talk.say(5, at: 0.8)
        #expect(!talk.book.isLost && talk.changes == 2 && talk.book.doubtedFrom == nil)
    }

    @Test("Spanish heard as English is called another language")
    func realWrong() throws {
        let verdicts = Self.verdicts(on: [
        (0, 13, 0.34), (1, 39, 0.13), (9, 46, 0.27), (15, 10, 0.83), (18, 10, 0.85), (22, 10, 0.46), (24, 30, 0.61), (30, 2, 0.38), (32, 19, 0.19),
        (38, 4, 0.69), (39, 94, 0.14), (50, 120, 0.11), (68, 49, 0.40), (77, 22, 0.26)
        ])
        let first = try #require(verdicts.first)
        #expect(first.isLost && first.at <= 40 && verdicts.count == 1)
    }

    @Test("English mumbled over gunfire is still English")
    func realMumbling() {
        let verdicts = Self.verdicts(on: [
        (0, 1, 0.58), (3, 15, 0.28), (23, 21, 0.26), (26, 24, 0.52), (28, 46, 0.35), (46, 12, 0.18), (55, 12, 0.19), (61, 30, 0.37), (63, 12, 0.20),
        (68, 26, 0.42), (71, 15, 0.81), (79, 49, 0.35), (88, 15, 0.46), (114, 17, 0.73), (118, 9, 0.65), (120, 18, 0.19), (125, 19, 0.63)
        ])
        #expect(verdicts.isEmpty)
    }

    @Test("a few garbled sentences in a lively talk change nothing")
    func realLively() {
        let verdicts = Self.verdicts(on: [
        (60, 5, 0.70), (60, 33, 0.59), (63, 26, 0.52), (65, 20, 0.96), (65, 5, 0.57), (66, 11, 0.76), (67, 25, 0.85), (68, 5, 0.72), (70, 32, 0.78),
        (71, 46, 0.73), (74, 36, 0.87), (77, 27, 0.72), (79, 18, 0.74), (80, 32, 0.81), (82, 60, 0.74), (84, 7, 0.31), (85, 43, 0.76),
        (87, 18, 0.65), (88, 18, 0.40), (89, 33, 0.49), (90, 4, 0.64), (90, 50, 0.83), (93, 5, 0.75), (93, 17, 0.90), (94, 22, 0.74), (95, 18, 0.84),
        (96, 18, 0.81), (98, 17, 0.71), (98, 5, 0.84), (98, 11, 0.47), (99, 5, 0.70), (99, 5, 0.65), (100, 41, 0.80), (101, 23, 0.71),
        (102, 21, 0.77), (102, 17, 0.62), (103, 16, 0.74), (104, 44, 0.77), (109, 32, 0.36), (111, 15, 0.57), (111, 98, 0.23), (121, 28, 0.22),
        (126, 9, 0.94), (126, 4, 0.59), (126, 9, 0.86), (127, 4, 0.81), (128, 9, 0.58), (129, 31, 0.52), (130, 5, 0.69), (130, 5, 0.84),
        (132, 14, 0.67), (133, 34, 0.88)
        ])
        #expect(verdicts.isEmpty)
    }
}
