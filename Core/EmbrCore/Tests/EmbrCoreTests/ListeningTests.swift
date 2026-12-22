import Foundation
import Testing
@testable import EmbrCore

@Suite("Listening: the sound playlist")
struct DatedPlaylistTests {
    private static let address = URL(string: "https://video-weaver.fra02.hls.ttvnw.net/v1/playlist/abc.m3u8")!

    private static let live = """
    #EXTM3U
    #EXT-X-VERSION:3
    #EXT-X-TARGETDURATION:5
    #EXT-X-MEDIA-SEQUENCE:100
    #EXT-X-TWITCH-ELAPSED-SECS:200.000
    #EXT-X-PROGRAM-DATE-TIME:2026-12-22T09:00:00.000Z
    #EXTINF:2.000,live
    https://cdn.example/100.ts
    #EXT-X-PROGRAM-DATE-TIME:2026-12-22T09:00:02.000Z
    #EXTINF:2.000,live
    https://cdn.example/101.ts
    #EXT-X-TWITCH-PREFETCH:https://cdn.example/102.ts
    #EXT-X-TWITCH-PREFETCH:https://cdn.example/103.ts
    """

    private static func read(_ text: String) throws -> DatedPlaylist {
        var rewriter = LivePlaylistRewriter(latency: .hyper)
        return try #require(DatedPlaylist(rewriter.rewrite(text, playlistURL: address), url: address))
    }

    private static let nine = ISO8601DateFormatter().date(from: "2026-12-22T09:00:00Z")!.timeIntervalSince1970

    @Test("A live playlist lists the two segments still being written, each at its own time")
    func livePlaylist() throws {
        let playlist = try Self.read(Self.live)
        #expect(playlist.segments.map(\.sequence) == [100, 101, 102, 103])
        #expect(playlist.segments.map { $0.start - Self.nine } == [0, 2, 4, 6])
        #expect(playlist.isGrowing)
        #expect(playlist.segment(after: 101)?.sequence == 102)
        #expect(playlist.segment(after: 103) == nil)
        #expect(playlist.segment(after: 12)?.sequence == 100)
    }

    @Test("The segment at a moment is the one playing then, or the nearest end")
    func segmentAtTime() throws {
        let playlist = try Self.read(Self.live)
        #expect(playlist.segment(at: Self.nine + 3.9)?.sequence == 101)
        #expect(playlist.segment(at: Self.nine + 4)?.sequence == 102)
        #expect(playlist.segment(at: Self.nine - 60)?.sequence == 100)
        #expect(playlist.segment(at: Self.nine + 60)?.sequence == 103)
    }

    @Test("A playlist that is an ad and nothing else has nothing to listen to")
    func onlyAds() throws {
        let text = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:5
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-DATERANGE:ID="stitched-ad-1",CLASS="twitch-stitched-ad",START-DATE="2026-12-22T09:00:00.000Z",DURATION=15.0
        #EXT-X-DISCONTINUITY
        #EXT-X-PROGRAM-DATE-TIME:2026-12-22T09:00:00.000Z
        #EXTINF:2.002,Amazon|123
        https://cdn.example/ad0.ts
        #EXT-X-PROGRAM-DATE-TIME:2026-12-22T09:00:02.002Z
        #EXTINF:2.002,Amazon|123
        https://cdn.example/ad1.ts
        """
        let playlist = try Self.read(text)
        #expect(playlist.segments.isEmpty)
        #expect(playlist.isGrowing)
    }

    @Test("A recording counts from its beginning where it states no dates, and resolves its own addresses")
    func recording() throws {
        let text = """
        #EXTM3U
        #EXT-X-TARGETDURATION:10
        #EXT-X-PLAYLIST-TYPE:EVENT
        #EXT-X-MAP:URI="init-0.mp4"
        #EXTINF:10.000,
        0.mp4
        #EXTINF:10.000,
        1.mp4
        #EXT-X-ENDLIST
        """
        let playlist = try Self.read(text)
        #expect(playlist.segments.map(\.start) == [0, 10])
        #expect(playlist.segments.map(\.url.lastPathComponent) == ["0.mp4", "1.mp4"])
        #expect(playlist.segments.first?.url.host == "video-weaver.fra02.hls.ttvnw.net")
        #expect(playlist.segments.first?.initialization?.lastPathComponent == "init-0.mp4")
        #expect(!playlist.isGrowing)
    }

    @Test("A master playlist or a page of HTML is not one")
    func notMedia() {
        #expect(DatedPlaylist("<html></html>", url: Self.address) == nil)
        #expect(DatedPlaylist("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\na.m3u8", url: Self.address) == nil)
    }
}

@Suite("Listening: time")
struct ListeningTimeTests {
    @Test("Sound without a hole keeps one anchor and tells the time of every second")
    func steadySound() {
        var clock = SoundClock()
        for piece in 0 ..< 600 { clock.add(0.1, saidAt: 5000 + Double(piece) * 0.1 + (piece.isMultiple(of: 7) ? 0.03 : 0)) }
        #expect(abs(clock.heard - 60) < 0.001)
        #expect(abs(clock.time(at: 0) - 5000) < 0.05)
        #expect(abs(clock.time(at: 42.5) - 5042.5) < 0.05)
    }

    @Test("An ad cut out of the sound moves everything after it, and nothing before it")
    func hole() {
        var clock = SoundClock()
        clock.add(10, saidAt: 100)
        clock.add(10, saidAt: 140)
        #expect(clock.time(at: 9.9) == 109.9)
        #expect(clock.time(at: 10) == 140)
        #expect(clock.time(at: 15) == 145)
    }

    @Test("Stretches listened to join up, and the first gap after a moment is found")
    func stretches() {
        var heard = ListenedStretches()
        heard.add(from: 10, to: 20)
        heard.add(from: 40, to: 50)
        #expect(heard.knownUntil(from: 12) == 20)
        #expect(heard.knownUntil(from: 30) == 30)
        #expect(heard.stretches.count == 2)
        heard.add(from: 20.3, to: 39.8)
        #expect(heard.stretches == [10 ... 50])
        #expect(heard.knownUntil(from: 9.6) == 50)
        heard.add(from: 5, to: 5)
        #expect(heard.stretches == [10 ... 50])
    }

    @Test("Stretches agree with a count of every tenth of a second")
    func stretchesAgainstCount() {
        var random = SeededGenerator(seed: 7)
        for _ in 0 ..< 200 {
            var heard = ListenedStretches()
            var known = Set<Int>()
            for _ in 0 ..< 12 {
                let from = Int.random(in: 0 ..< 100, using: &random) * 10, length = Int.random(in: 1 ... 12, using: &random) * 10
                heard.add(from: Double(from) / 10, to: Double(from + length) / 10)
                known.formUnion(from ..< from + length)
            }
            for second in 0 ..< 110 {
                var end = second * 10
                while known.contains(end) { end += 1 }
                #expect(heard.knownUntil(from: Double(second)) == Double(end) / 10)
            }
        }
    }

    @Test("A part the live stream had nothing in is passed over, unless the recording can be asked for it")
    func holes() {
        var heard = ListenedStretches()
        heard.add(from: 10, to: 20)
        heard.addHole(from: 20, to: 50)
        heard.add(from: 50.2, to: 60)
        #expect(heard.knownUntil(from: 12) == 20)
        #expect(heard.knownUntil(from: 12, passingHoles: true) == 60)
        #expect(heard.knownUntil(from: 25) == 25)
        #expect(heard.knownUntil(from: 25, passingHoles: true) == 60)
        heard.add(from: 19, to: 51)
        #expect(heard.knownUntil(from: 12) == 60)
    }

    @Test("What was heard but never written down is listened to again")
    func takesBack() {
        var heard = ListenedStretches()
        heard.add(from: 10, to: 60)
        heard.add(from: 80, to: 90)
        heard.remove(from: 50, to: 60)
        #expect(heard.stretches == [10 ... 50, 80 ... 90])
        heard.remove(from: 20, to: 85)
        #expect(heard.stretches == [10 ... 20, 85 ... 90])
        heard.remove(from: 0, to: 100)
        #expect(heard.stretches.isEmpty)
    }

    @Test("The ledger keeps lines in the order they were said and knows what it holds")
    func ledger() {
        var ledger = SpokenLedger()
        _ = ledger.add(from: 10, to: 12, spoken: "b", translation: nil)
        _ = ledger.add(from: 2, to: 4, spoken: "a", translation: .init("A", in: "en"))
        let last = ledger.add(from: 20, to: 25, spoken: "c", translation: nil)
        #expect(ledger.lines.map(\.spoken) == ["a", "b", "c"])
        #expect(ledger.lines.map { $0.text(in: "en") } == ["A", "b", "c"])
        #expect(last.id == 2)
        #expect(ledger.covers(11) && ledger.covers(3) && !ledger.covers(7) && !ledger.covers(1))
    }

    @Test("A line moves to when it was really said and keeps its place among the others")
    func movesLines() {
        var ledger = SpokenLedger()
        let first = ledger.add(from: 10, to: 12, spoken: "one", translation: nil)
        ledger.add(from: 14, to: 15, spoken: "two", translation: nil)
        ledger.move(first, from: 20, to: 21)
        #expect(ledger.lines.map(\.spoken) == ["two", "one"])
        #expect(ledger.line(at: 20.5)?.id == first.id)
        ledger.removeAll()
        ledger.move(first, from: 1, to: 2)
        #expect(ledger.lines.isEmpty)
    }

    @Test("A line is read in the language it was put into, and as it was spoken in every other")
    func retold() {
        var ledger = SpokenLedger()
        let first = ledger.add(from: 10, to: 12, spoken: "hola", translation: .init("hello", in: "en"), ready: 4)
        let second = ledger.add(from: 14, to: 15, spoken: "adiós", translation: nil)
        #expect(ledger.lines.map { $0.text(in: "en") } == ["hello", "adiós"])
        #expect(ledger.lines.map { $0.text(in: "fi") } == ["hola", "adiós"])
        #expect(ledger.lines.map { $0.text(in: nil) } == ["hola", "adiós"])
        ledger.retell(second.id, as: .init("hei hei", in: "fi"))
        ledger.retell(first.id, as: .init("hei", in: "fi"))
        ledger.retell(99, as: .init("nobody", in: "fi"))
        #expect(ledger.lines.map { $0.text(in: "fi") } == ["hei", "hei hei"])
        #expect(ledger.lines[0].ready == 4 && ledger.lines[0].from == 10)
        ledger.move(first, from: 20, to: 21)
        #expect(ledger.lines.last?.text(in: "fi") == "hei")
    }

    @Test("Going back to a line that came late shows it with its first word")
    func wentBack() {
        var ledger = SpokenLedger()
        ledger.add(from: 10, to: 12, spoken: "That one came late", translation: nil, ready: 14)
        #expect(ledger.lines[0].shownFrom == 14 && ledger.shown(at: 14.5).count == 1)
        ledger.forgetArrivals()
        #expect(ledger.lines[0].shownFrom == 10 && ledger.shown(at: 11).count == 1 && ledger.shown(at: 14.5).isEmpty)
        #expect(ledger.lines.map(\.id) == [0])
    }

    @Test("A line comes with its first word, stays until it is read, and at most two are up at once")
    func onScreen() {
        var ledger = SpokenLedger()
        ledger.add(from: 10, to: 11, spoken: "Good evening everyone", translation: nil, ready: 5)
        ledger.add(from: 11.2, to: 13, spoken: "and welcome to the stream", translation: nil, ready: 6)
        ledger.add(from: 13, to: 15, spoken: "we are playing something new", translation: nil, ready: 8)
        func up(_ time: Double) -> [Int] { ledger.shown(at: time).map(\.id) }
        #expect(up(9.9).isEmpty)
        #expect(up(10) == [0])
        #expect(up(11.5) == [1], "a line said in good time gives way to the next")
        #expect(up(13.1) == [2])
        #expect(up(15.4) == [2])
        #expect(up(17).isEmpty)
    }

    @Test("Lines that come late together are read one above the other")
    func lateTogether() {
        var ledger = SpokenLedger()
        ledger.add(from: 10, to: 13, spoken: "We are playing something new tonight", translation: nil, ready: 16)
        ledger.add(from: 13, to: 15, spoken: "and I have never seen it before", translation: nil, ready: 16)
        ledger.add(from: 15, to: 16, spoken: "so bear with me", translation: nil, ready: 16)
        func up(_ time: Double) -> [Int] { ledger.shown(at: time).map(\.id) }
        #expect(up(16.1) == [1, 2], "never more than two")
        #expect(up(17.4) == [1, 2], "the older one still has to be read")
        #expect(up(18) == [2], "and the newer one after it")
        #expect(up(24).isEmpty)
    }

    @Test("A late line stays up long enough to be read, and one said earlier is in its place when the viewer goes back")
    func lateLine() {
        var ledger = SpokenLedger()
        let line = ledger.add(from: 10, to: 11, spoken: "This one was late by quite a bit", translation: nil, ready: 14)
        #expect(line.lead == -4)
        #expect(ledger.shown(at: 14).count == 1)
        #expect(ledger.shown(at: 14 + line.readingTime(in: nil) - 0.1).count == 1)
        #expect(ledger.shown(at: 14 + line.readingTime(in: nil) + 0.1).isEmpty)
        #expect(ledger.shown(at: 10.5).count == 1)
        #expect(ledger.line(at: 30)?.id == line.id && ledger.line(at: 3) == nil)
    }

    @Test("Japanese gets more time per letter")
    func readingTime() {
        func time(_ text: String) -> Double { SpokenLine(id: 0, from: 0, to: 0, spoken: text, translation: nil).readingTime(in: nil) }
        #expect(time("Hi") == 1.3)
        #expect(time("今日の晩御飯は何を食べましたか") > time("abcdefghijklmno"))
        #expect(time(String(repeating: "word ", count: 17)) > 4.5)
    }

    @Test("A line stays up for as long as the words that are read take")
    func readingTimeOfWhatIsRead() {
        var ledger = SpokenLedger()
        let long = "and that is why I never went back to that place again in my whole life"
        let line = ledger.add(from: 10, to: 11, spoken: "nunca", translation: .init(long, in: "en"), ready: 12)
        #expect(line.readingTime(in: nil) == 1.3 && line.readingTime(in: "de") == 1.3)
        #expect(line.readingTime(in: "en") > 4)
        #expect(ledger.shown(at: 15).isEmpty)
        ledger.language = "en"
        #expect(ledger.shown(at: 15).count == 1)
    }

    @Test("The ledger is bounded")
    func ledgerLimit() {
        var ledger = SpokenLedger()
        for second in 0 ..< SpokenLedger.limit + 50 {
            _ = ledger.add(from: Double(second), to: Double(second) + 0.5, spoken: "\(second)", translation: nil)
        }
        #expect(ledger.lines.count == SpokenLedger.limit)
        #expect(ledger.lines.first?.spoken == "50")
    }

    @Test("The tally says how much later the picture would have to come")
    func tally() {
        var tally = ListeningTally()
        #expect(tally.summary == "no lines")
        for lead in 1 ... 18 { tally.add(lead: Double(lead) / 4) }
        tally.add(lead: -2)
        tally.add(lead: -6)
        #expect(tally.count == 20)
        #expect(tally.inTime() == 18)
        #expect(tally.inTime(withDelay: 2) == 19)
        #expect(tally.lead(reachedBy: 0.95) == -2)
        #expect(tally.delay(for: 0.95) == 2)
        #expect(tally.delay(for: 0.9) == 0)
    }
}

@Suite("Listening: lines out of a changing guess")
struct SteadyCutterTests {
    @Test("A word counts once it has not changed for nine tenths of a second")
    func steadiness() {
        var cutter = SteadyCutter(joiner: " ")
        #expect(cutter.grow("Hello there.", to: 1).isEmpty)
        #expect(cutter.grow("Hello there. How", to: 1.5).isEmpty)
        let clauses = cutter.grow("Hello there. How are", to: 2)
        #expect(clauses.map(\.text) == ["Hello there."])
        #expect(clauses.first?.isSettled == false)
    }

    @Test("A word that changes starts again")
    func changedWord() {
        var cutter = SteadyCutter(joiner: " ")
        _ = cutter.grow("I like cats.", to: 1)
        #expect(cutter.grow("I like hats.", to: 1.8).isEmpty)
        #expect(cutter.grow("I like hats.", to: 2.5).isEmpty)
        #expect(cutter.grow("I like hats.", to: 2.8).map(\.text) == ["I like hats."])
    }

    @Test("A long sentence is cut at a comma after five seconds, and before its last word without one")
    func longSentence() {
        var cutter = SteadyCutter(joiner: " ")
        _ = cutter.grow("so we were walking down there, and", to: 1)
        #expect(cutter.grow("so we were walking down there, and then", to: 4).isEmpty)
        #expect(cutter.grow("so we were walking down there, and then she", to: 6).map(\.text) == ["so we were walking down there,"])
        var plain = SteadyCutter(joiner: " ")
        _ = plain.grow("so we were walking down there", to: 1)
        #expect(plain.grow("so we were walking down there", to: 6).map(\.text) == ["so we were walking down"])
    }

    @Test("Settled text brings only what was not sent, and nothing twice")
    func settling() {
        var cutter = SteadyCutter(joiner: " ")
        _ = cutter.grow("One. Two", to: 1)
        #expect(cutter.grow("One. Two three", to: 2).map(\.text) == ["One."])
        #expect(cutter.settle([TimedText("One.", from: 0, to: 1), TimedText(" Two", from: 1.2, to: 2), TimedText(" three four.", from: 2, to: 4)], to: 4.5).rest
            == [SpokenClause(text: "Two three four.", from: 1.2, to: 4, isSettled: true)])
        #expect(cutter.settle([], to: 5) == Settlement(rest: [], moves: []))
    }

    @Test("Settled text tells when the clauses sent before were really said")
    func settledTimes() {
        var cutter = SteadyCutter(joiner: " ")
        _ = cutter.grow("Well then. That's it. And", to: 9)
        let early = cutter.grow("Well then. That's it. And now", to: 10)
        #expect(early.map(\.text) == ["Well then. That's it."])
        let settled = cutter.settle([
            TimedText("Well", from: 7.1, to: 7.4), TimedText(" then.", from: 7.4, to: 8), TimedText(" That", from: 8.1, to: 8.3),
            TimedText("'s", from: 8.3, to: 8.4), TimedText(" it.", from: 8.4, to: 8.7), TimedText(" And", from: 9.2, to: 9.4), TimedText(" now.", from: 9.4, to: 9.8)
        ], to: 12)
        #expect(settled.moves == early.map { Settlement.Move(clause: $0, from: 7.1, to: 8.7) })
        #expect(settled.rest == [SpokenClause(text: "And now.", from: 9.2, to: 9.8, isSettled: true)])
    }

    @Test("Much text settled at once is cut at silences and sentence ends")
    func settledCuts() {
        var cutter = SteadyCutter(joiner: " ")
        let words = "Oh. Yes. So we went down there and it was a mess, a real mess I tell you with no end to it at all".split(separator: " ")
        let times = words.indices.map { Double($0) * 0.4 + ($0 >= 2 ? 20 : 0) }
        let settled = cutter.settle(zip(words, times).map { TimedText(" " + $0, from: $1, to: $1 + 0.4) }, to: 40)
        #expect(settled.rest.map(\.text) == ["Oh. Yes.", "So we went down there and it was a mess, a real mess I tell you with no end to it at all"])
        #expect(settled.rest.map(\.from).first == 0 && abs(settled.rest[1].from - 20.8) < 0.001)
        let endless = cutter.settle((0 ..< 100).map { TimedText(" w\($0)", from: 40 + Double($0) * 0.4, to: 40.4 + Double($0) * 0.4) }, to: 90)
        #expect(endless.rest.count == 5 && endless.rest.allSatisfy { $0.to - $0.from < 9.5 })
        #expect(endless.rest.map(\.text).joined(separator: " ") == (0 ..< 100).map { "w\($0)" }.joined(separator: " "))
    }

    @Test("Words after a silence were said just now, not somewhere in the silence")
    func afterSilence() {
        var cutter = SteadyCutter(joiner: " ")
        #expect(cutter.settle([TimedText("How are you doing today?", from: 1.3, to: 3)], to: 22).rest.first?.from == 1.3)
        _ = cutter.grow("Where", to: 24.2)
        _ = cutter.grow("Where is the big cat", to: 24.2)
        _ = cutter.grow("Where is the big cat?", to: 25.1)
        let clause = cutter.grow("Where is the big cat?", to: 26.1).first
        #expect(clause?.text == "Where is the big cat?")
        #expect(abs((clause?.from ?? 0) - 22.86) < 0.6)
        #expect(abs((clause?.to ?? 0) - 24.12) < 0.3)
    }

    @Test("Japanese is cut letter by letter")
    func japanese() {
        var cutter = SteadyCutter(joiner: "")
        _ = cutter.grow("これはテストです。", to: 1)
        #expect(cutter.grow("これはテストです。次", to: 2).map(\.text) == ["これはテストです。"])
        let settled = cutter.settle([TimedText("これは", from: 0, to: 0.6), TimedText("テストです。", from: 0.6, to: 1.8), TimedText("次の行", from: 2, to: 2.6)], to: 3)
        #expect(settled.rest == [SpokenClause(text: "次の行", from: 2, to: 2.6, isSettled: true)])
        #expect(settled.moves.map(\.to) == [1.8])
    }

    @Test("However the guess grows, every word comes out once and in order")
    func nothingLost() {
        var random = SeededGenerator(seed: 99)
        for _ in 0 ..< 300 {
            let words = (0 ..< Int.random(in: 1 ... 60, using: &random)).map { index in
                "w\(index)" + (["", "", "", ",", ".", "?"].randomElement(using: &random) ?? "")
            }
            var cutter = SteadyCutter(joiner: " ")
            var out: [String] = []
            var known = 0, time = 0.0
            while known < words.count {
                known = min(words.count, known + Int.random(in: 0 ... 4, using: &random))
                time += Double.random(in: 0.2 ... 1.5, using: &random)
                out += cutter.grow(words.prefix(known).joined(separator: " "), to: time).map(\.text)
            }
            out += cutter.settle(words.map { TimedText(" " + $0, from: 0, to: time) }, to: time + 1).rest.map(\.text)
            #expect(out.joined(separator: " ") == words.joined(separator: " "))
        }
    }

    @Test("Clauses come with times that never run backwards")
    func times() {
        var random = SeededGenerator(seed: 3)
        var cutter = SteadyCutter(joiner: " ")
        var last = 0.0, time = 0.0, settled = 0.0
        for round in 0 ..< 400 {
            time += Double.random(in: 0.2 ... 1.2, using: &random)
            let text = (0 ..< round % 25).map { "w\($0)" + ($0 % 6 == 5 ? "." : "") }.joined(separator: " ")
            let clauses = round % 25 == 24 ? cutter.settle([TimedText(text, from: settled, to: time)], to: time).rest : cutter.grow(text, to: time)
            for clause in clauses {
                #expect(clause.from <= clause.to)
                #expect(clause.from >= last - (clause.isSettled ? 2 : 0.001))
                last = clause.from
            }
            if round % 25 == 24 { settled = time }
        }
    }
}

@Suite("Listening: a translation that reads on")
struct RunningTranslationTests {
    @Test("Only what is new since the last line is shown")
    func readsOn() {
        var running = RunningTranslation(joiner: " ")
        #expect(running.sentence(with: "Hola amigos,") == "Hola amigos,")
        #expect(running.unseen(of: "Hello my dear friends,") == "Hello my dear friends,")
        running.add("Hola amigos,", translation: "Hello my dear friends,")
        #expect(running.sentence(with: "bienvenidos al directo.") == "Hola amigos, bienvenidos al directo.")
        #expect(running.unseen(of: "Hello my dear friends, welcome to the stream.") == "welcome to the stream.")
    }

    @Test("A translation that turned the sentence round is not guessed at")
    func turnedRound() {
        var running = RunningTranslation(joiner: " ")
        running.add("uno dos tres", translation: "one two three four")
        #expect(running.unseen(of: "a wholly different sentence here") == nil)
        #expect(running.unseen(of: "one two three four") == nil)
    }

    @Test("A sentence end starts afresh, and so does a sentence without end")
    func afresh() {
        var running = RunningTranslation(joiner: " ")
        running.add("Hola.", translation: "Hello.")
        #expect(running.sentence(with: "Adiós.") == "Adiós.")
        for _ in 0 ..< 60 { running.add("palabra larga", translation: "long word") }
        #expect(running.sentence(with: "fin").count < 270)
    }
}

@Suite("Listening: a message read aloud")
struct SpokenMatcherTests {
    @Test("A message read out word for word is found, with the time it was read")
    func readAloud() {
        var matcher = SpokenMatcher(language: "en-US")
        matcher.add(message: "a", text: "what keyboard are you using today", at: 100)
        #expect(matcher.hear("So that was a pretty good round.", from: 101, to: 104).isEmpty)
        let matches = matcher.hear("What keyboard are you using today? It is a custom one.", from: 110, to: 116)
        #expect(matches.map(\.messageID) == ["a"])
        #expect(matches.first?.from == 110)
        #expect((matches.first?.share ?? 0) == 1)
        #expect(matcher.hear("What keyboard are you using today?", from: 118, to: 120).isEmpty)
    }

    @Test("A message read across two lines is found")
    func acrossLines() {
        var matcher = SpokenMatcher(language: "en")
        matcher.add(message: "a", text: "have you ever played the old Zelda games", at: 100)
        #expect(matcher.hear("Have you ever played", from: 105, to: 107).isEmpty)
        #expect(matcher.hear("the old Zelda games? Yeah.", from: 107, to: 109).map(\.messageID) == ["a"])
    }

    @Test("A few words heard wrongly do not hide it")
    func roughly() {
        var matcher = SpokenMatcher(language: "en")
        matcher.add(message: "a", text: "how long did the dragon fight take you", at: 0)
        #expect(matcher.hear("How long did that dragon fight take?", from: 8, to: 10).count == 1)
    }

    @Test("Talk that merely shares its small words is not a reading")
    func smallWords() {
        var matcher = SpokenMatcher(language: "en")
        matcher.add(message: "a", text: "do you like it when they do that", at: 0)
        matcher.add(message: "b", text: "lol nice", at: 0)
        matcher.add(message: "c", text: "the boss is behind the waterfall", at: 0)
        #expect(matcher.hear("Do you like it when they do that to you though.", from: 5, to: 8).isEmpty)
        #expect(matcher.hear("I am behind on the videos.", from: 9, to: 11).isEmpty)
        #expect(!matcher.canRecognise("lol nice") && matcher.canRecognise("the boss is behind the waterfall"))
    }

    @Test("A reading too long after the message, or before it, does not count")
    func outOfTime() {
        var late = SpokenMatcher(language: "en")
        late.add(message: "a", text: "which mountain is the highest here", at: 0)
        #expect(late.hear("Which mountain is the highest here?", from: 60, to: 62).isEmpty)
        var early = SpokenMatcher(language: "en")
        early.add(message: "a", text: "which mountain is the highest here", at: 100)
        #expect(early.hear("Which mountain is the highest here?", from: 80, to: 82).isEmpty)
    }

    @Test("Of two messages with the same words one is read, and the fuller reading wins")
    func onlyOne() {
        var matcher = SpokenMatcher(language: "en")
        matcher.add(message: "copy", text: "please play the piano song again tonight maybe", at: 1)
        matcher.add(message: "first", text: "please play the piano song again", at: 2)
        #expect(matcher.hear("Please play the piano song again.", from: 6, to: 8).map(\.messageID) == ["first"])
    }

    @Test("A message taken out of chat is not found")
    func removed() {
        var matcher = SpokenMatcher(language: "en")
        matcher.add(message: "a", text: "which mountain is the highest here", at: 0)
        matcher.remove(message: "a")
        #expect(matcher.hear("Which mountain is the highest here?", from: 3, to: 5).isEmpty)
    }

    @Test("Japanese is matched by its letters")
    func japanese() {
        var matcher = SpokenMatcher(language: "ja-JP")
        matcher.add(message: "a", text: "今日の晩御飯は何を食べましたか？", at: 0)
        #expect(matcher.hear("えーと、今日の晩御飯は何を食べましたか。", from: 6, to: 10).map(\.messageID) == ["a"])
    }

    @Test("A busy chat is searched in no time")
    func busyChat() {
        var random = SeededGenerator(seed: 5)
        let words = (0 ..< 800).map { "word\($0)" }
        var matcher = SpokenMatcher(language: "en")
        for index in 0 ..< 5000 {
            let text = (0 ..< Int.random(in: 3 ... 20, using: &random)).map { _ in words.randomElement(using: &random)! }.joined(separator: " ")
            matcher.add(message: "\(index)", text: text, at: Double(index) / 120)
        }
        let clock = ContinuousClock()
        let spent = clock.measure {
            for second in 0 ..< 10 {
                let text = (0 ..< 14).map { _ in words.randomElement(using: &random)! }.joined(separator: " ")
                #expect(matcher.hear(text, from: 30 + Double(second), to: 31 + Double(second)).isEmpty)
            }
        }
        #expect(spent < .seconds(2))
    }
}

@Suite("Listening: languages")
struct SpokenLanguageTests {
    @Test("Twitch's labels become identifiers an engine knows")
    func labels() {
        #expect(SpokenLanguage.identifier(forTwitch: "es") == "es")
        #expect(SpokenLanguage.identifier(forTwitch: "EN") == "en")
        #expect(SpokenLanguage.identifier(forTwitch: "zh-hk") == "yue")
        #expect(SpokenLanguage.identifier(forTwitch: "other") == nil)
        #expect(SpokenLanguage.identifier(forTwitch: "asl") == nil)
        #expect(SpokenLanguage.identifier(forTwitch: "") == nil)
        #expect(SpokenLanguage.identifier(forTwitch: nil) == nil)
    }

    @Test("Japanese and Chinese are joined without spaces")
    func joiners() {
        #expect(SpokenLanguage.joiner(for: "ja-JP").isEmpty)
        #expect(SpokenLanguage.joiner(for: "zh_CN").isEmpty)
        #expect(SpokenLanguage.joiner(for: "yue-CN").isEmpty)
        #expect(SpokenLanguage.joiner(for: "ko-KR") == " ")
    }

    @Test("A lone full stop is not speech")
    func readable() {
        #expect(!SpokenLanguage.isReadable("."))
        #expect(!SpokenLanguage.isReadable(". a"))
        #expect(SpokenLanguage.isReadable("よな"))
        #expect(SpokenLanguage.isReadable("No."))
    }
}

@Suite("Listening: where to listen while the picture is back in the stream")
struct ListeningPlanTests {
    @Test("Going back over what was heard changes nothing, and neither does being live")
    func staysAtTheEnd() {
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: nil, known: 1000, tapeHolds: true, recording: 0) == nil)
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: 700, known: 1000, tapeHolds: false, recording: 0) == nil)
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: 990, known: 1000, tapeHolds: false, recording: 0) == nil)
    }

    @Test("A part nobody heard is listened to from the tape, else from the recording, else not at all")
    func catchesUp() {
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: 800, known: 800, tapeHolds: true, recording: 0) == .stream)
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: 100, known: 110, tapeHolds: false, recording: 0) == .recording)
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: 100, known: 100, tapeHolds: false, recording: 200) == nil)
        #expect(ListeningPlan.change(from: .stream, at: 1000, isAtEnd: false, picture: 100, known: 100, tapeHolds: false, recording: nil) == nil)
    }

    @Test("What is on its way is left alone, and a jump away from it is followed")
    func followsJumps() {
        #expect(ListeningPlan.change(from: .recording, at: nil, isAtEnd: false, picture: 103, known: 103, tapeHolds: false, recording: 0) == nil)
        #expect(ListeningPlan.change(from: .recording, at: 100, isAtEnd: false, picture: 103, known: 103, tapeHolds: false, recording: 0) == nil)
        #expect(ListeningPlan.change(from: .recording, at: 145, isAtEnd: false, picture: 400, known: 400, tapeHolds: false, recording: 0) == .recording)
        #expect(ListeningPlan.change(from: .recording, at: 145, isAtEnd: false, picture: 60, known: 60, tapeHolds: false, recording: 0) == .recording)
        #expect(ListeningPlan.change(from: .recording, at: 985, isAtEnd: true, picture: 970, known: 985, tapeHolds: true, recording: 0) == .stream)
        #expect(ListeningPlan.change(from: .recording, at: 978, isAtEnd: false, picture: 970, known: 978, tapeHolds: true, recording: 0) == nil)
        #expect(ListeningPlan.change(from: .recording, at: 500, isAtEnd: false, picture: nil, known: 0, tapeHolds: false, recording: 0) == .stream)
    }

    /// Plays a page through an hour: the picture jumps about, and what listens moves at its own speed.
    @Test("Wherever the viewer goes, what they come to was listened to before they get there, within a few seconds of a jump")
    func hearsAheadOfThePicture() {
        var random = SeededGenerator(seed: 21)
        for _ in 0 ..< 40 {
            var heard = ListenedStretches()
            var now = 10_000.0, behind = 0.0, late = 0.0, restarts = 0, jumps = 0
            var place = ListeningPlan.Place.stream, position = now - 12, startsIn = 0.0
            let openedAt = now - 28, recordingStart: Double? = Bool.random(using: &random) ? 2000 : nil
            func holds(_ moment: Double) -> Bool { moment >= max(openedAt, now - 270) && moment < now - 2 }
            for step in 0 ..< 3600 {
                now += 1
                if step % 60 == 30 {
                    jumps += 1
                    let furthest = recordingStart.map { now - 40 - $0 } ?? min(260, now - openedAt - 12)
                    behind = Double.random(in: 0 ..< 1, using: &random) < 0.3 ? 0 : Double.random(in: 5 ... max(6, min(furthest, 2500)), using: &random)
                }
                let picture = now - 10 - behind
                let known = heard.knownUntil(from: picture)
                if let next = ListeningPlan.change(from: place, at: position, isAtEnd: position >= (place == .stream ? now - 2 : now - 14), picture: behind > 0 ? picture : nil, known: known, tapeHolds: holds(known), recording: recordingStart) {
                    (place, position, startsIn) = (next, behind > 0 ? known : picture, 3)
                    restarts += 1
                }
                if startsIn > 0 { startsIn -= 1; continue }
                let end = place == .stream ? now - 1 : min(picture + 45, now - 13)
                var budget = 12.0
                while position < end, budget > 0 {
                    let to = min(position + 2, end)
                    if heard.knownUntil(from: position) < to { heard.add(from: position, to: to); budget -= 2 }
                    position = to
                }
                if step % 60 > 40 || step % 60 < 30, heard.knownUntil(from: picture) < picture + 3 { late += 1 }
            }
            #expect(late == 0)
            #expect(restarts <= jumps * 2)
        }
    }
}
