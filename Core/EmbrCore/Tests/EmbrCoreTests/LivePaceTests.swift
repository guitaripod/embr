import Foundation
import Testing
@testable import EmbrCore

@Suite("Live pace")
struct LivePaceTests {
    /// A stream that plays `latency` seconds behind live at the pace it is told, and loses `cost` seconds with every change
    /// of it. Every two seconds a piece comes in, up to `late` seconds later than that, and is looked at where the picture
    /// is; twice a second how much is ahead of it.
    private struct Stream {
        var pace = LivePace()
        var latency = 10.0
        /// How far behind live the newest second is that can be played as its piece comes in.
        var nearest = 9.0
        var late = 0.0
        /// How long after a piece the picture is looked at.
        var phase = 0.0
        var turns = 0
        /// How often the picture came to the newest second at more than normal speed, which stops AVPlayer.
        var stops = 0
        private var ticks = 0
        private static let tick = 0.1
        private static let cost = 0.07

        init() {}

        private var newest: Double {
            let sincePiece = (Double(ticks) * Self.tick).truncatingRemainder(dividingBy: 2)
            return nearest + sincePiece + (sincePiece < late ? 2 : 0)
        }

        mutating func play(_ seconds: Double, jitter: Double = 0) {
            for _ in 0..<Int((seconds / Self.tick).rounded()) {
                ticks += 1
                latency += (1 - pace.rate) * Self.tick
                let before = pace.rate
                if pace.rate > 1, latency <= newest { stops += 1 }
                if ticks % 5 == 0 { pace.easeOff(with: latency - newest) }
                if ticks % 20 == Int(phase / Self.tick) {
                    pace.look(at: latency + ((ticks / 20).isMultiple(of: 2) ? jitter : -jitter), nearest: newest)
                }
                if pace.rate != before {
                    turns += 1
                    latency += Self.cost
                }
            }
        }
    }

    /// With less stream than this ahead of it as a piece comes in a picture on its way back stays where it is, and a moment
    /// more for the changes of speed.
    private static let leftover = 3.6

    @Test func aStreamThatNeedsNothingPlaysAsItIs() {
        var stream = Stream()
        stream.play(120)
        #expect(stream.latency == 10)
        #expect(stream.turns == 0)
        #expect(stream.pace.goal == nil)
    }

    @Test func whatIsAlreadyThereAddsNothing() {
        var stream = Stream()
        stream.pace.needed = 7.5
        stream.play(120)
        #expect(stream.latency == 10)
        #expect(stream.pace.added == 0)
        #expect(stream.pace.goal == nil)
    }

    @Test func itGainsWhatIsNeededAndStaysThere() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 12.5
        stream.play(10)
        #expect(stream.pace.rate < 1)
        #expect(stream.pace.goal == 12.5)
        stream.play(50)
        #expect((12.4...12.7).contains(stream.latency))
        #expect(stream.pace.rate == 1)
        #expect(stream.pace.added == 2.5)
        let there = stream.latency
        stream.play(1200, jitter: 0.05)
        #expect(stream.latency == there)
        #expect(stream.turns == 2)
    }

    @Test func aSecondTakesTwentySeconds() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 13
        stream.play(40)
        #expect((11.8...12.1).contains(stream.latency))
    }

    @Test func itNeverGainsMoreThanFiveSeconds() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 40
        stream.play(600)
        #expect((14.9...15.2).contains(stream.latency))
        #expect(stream.pace.added == LivePace.most)
    }

    @Test(arguments: (0..<20).map { Double($0) / 10 }) func itGivesBackWhatItTookButForTheLastPiece(phase: Double) {
        var stream = Stream()
        stream.phase = phase
        stream.play(10)
        stream.pace.needed = 14
        stream.play(120)
        #expect((13.8...14.2).contains(stream.latency))
        stream.pace.needed = nil
        let turns = stream.turns
        stream.play(200)
        #expect((10.0...stream.nearest + Self.leftover).contains(stream.latency), "\(stream.latency)")
        #expect(stream.pace.goal == 10)
        #expect(stream.stops == 0)
        #expect(stream.turns - turns <= 3, "\(stream.turns - turns)")
        let there = stream.latency
        stream.play(1200)
        #expect(there - stream.latency < 0.2)
        #expect(stream.pace.rate == 1)
    }

    /// Hurrying from one piece to the next and easing off in between costs more than it wins, and is heard.
    @Test(arguments: (0..<20).map { Double($0) / 10 }) func aHurryThatWouldBeShortIsNotBegun(phase: Double) {
        for start in stride(from: 10.5, through: 20, by: 0.5) {
            var stream = Stream()
            stream.phase = phase
            stream.play(10)
            stream.pace.needed = start
            stream.play(120)
            stream.pace.needed = nil
            let from = stream.latency, turns = stream.turns
            stream.play(400)
            #expect(stream.turns == turns || from - stream.latency > 0.3, "\(from) to \(stream.latency) with \(stream.turns - turns) turns")
            #expect(stream.turns - turns <= 3)
        }
    }

    @Test func aSmallerNeedGivesBackAPart() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 15
        stream.play(120)
        stream.pace.needed = 13
        stream.play(100)
        #expect((12.8...13.1).contains(stream.latency))
        #expect(stream.pace.added == 3)
        #expect(stream.stops == 0)
    }

    @Test func itDoesNotHurryPastWhereTheStreamComesInNow() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 15
        stream.play(120)
        stream.nearest = 11.5
        stream.pace.needed = nil
        stream.play(200)
        #expect((12.5...stream.nearest + Self.leftover).contains(stream.latency), "\(stream.latency)")
        #expect(stream.pace.rate == 1)
        #expect(stream.stops == 0)
    }

    /// A running recording or the tape with a viewer who catches up on it: a piece of `length` seconds comes in every
    /// `length` seconds, up to `late` seconds later than that, and twice in a second of picture it is looked at how much is
    /// ahead.
    private func catchUp(at speed: Double, length: Double, late: Double, ahead: Double, for seconds: Double) -> (stops: Int, fast: Double, shortAfter: Double?) {
        var pace = LivePace()
        pace.speed = speed
        let tick = 0.01
        var picture = 0.0, looked = 0.0, stops = 0, fast = 0.0, shortAfter: Double?
        for step in 1 ... Int(seconds / tick) {
            let time = Double(step) * tick
            picture += tick * pace.rate
            let pieces = (time / length).rounded(.down)
            let newest = ahead + length * (time - pieces * length < late ? max(0, pieces - 1) : pieces)
            if pace.rate > 1 { fast += tick }
            if pace.rate > 1, picture >= newest { stops += 1 }
            guard picture - looked >= 0.5 else { continue }
            looked = picture
            pace.easeOff(with: newest - picture)
            if pace.isShort, shortAfter == nil { shortAfter = time }
            #expect(pace.rate == (pace.isShort ? 1 : speed))
        }
        return (stops, fast, shortAfter)
    }

    @Test(arguments: [1.25, 1.5, 2.0], [2.0, 10.0]) func aViewerWhoCatchesUpNeverRunsIntoTheEnd(speed: Double, length: Double) throws {
        for late in stride(from: 0, to: length * 0.9, by: length / 7) {
            let run = catchUp(at: speed, length: length, late: late, ahead: 25, for: 300)
            #expect(run.stops == 0, "\(late) late")
            let short = try #require(run.shortAfter)
            #expect(short > (25 - 2.5 * speed - length - late) / (speed - 1))
            #expect(run.fast >= short - 0.6)
        }
    }

    @Test func nobodyHurriesBeforeItIsKnownHowMuchIsAhead() {
        var pace = LivePace()
        pace.speed = 2
        #expect(pace.rate == 1 && !pace.isShort)
        pace.easeOff(with: 20)
        #expect(pace.rate == 2)
        pace.easeOff(with: 1.5)
        #expect(pace.rate == 1 && pace.isShort)
        pace.rest()
        #expect(pace.isShort)
        pace.begin()
        #expect(pace.rate == 1 && !pace.isShort)
        pace.speed = 1
        pace.easeOff(with: 0.1)
        #expect(pace.rate == 1 && !pace.isShort)
        pace.speed = 0.5
        pace.easeOff(with: 20)
        #expect(pace.rate == 0.5)
    }

    @Test func aPictureAtTheNewestDoesNotHurry() {
        var pace = LivePace()
        pace.look(at: 6, nearest: 6)
        pace.look(at: 6, nearest: 6)
        pace.needed = 9
        pace.look(at: 6, nearest: 6)
        #expect(pace.rate < 1)
        pace.look(at: 6.6, nearest: 6)
        pace.needed = nil
        pace.look(at: 6.7, nearest: 5)
        #expect(pace.rate == 1)
        pace.easeOff(with: 3.6)
        #expect(pace.rate > 1)
        pace.easeOff(with: 0.9)
        #expect(pace.rate > 1)
        pace.easeOff(with: 0.7)
        #expect(pace.rate == 1)
        pace.easeOff(with: 3.4)
        #expect(pace.rate == 1)
        pace.rest()
        pace.easeOff(with: 9)
        #expect(pace.rate == 1)
    }

    @Test func aStallMovesWhereTheStreamPlaysByItself() {
        var stream = Stream()
        stream.play(10)
        stream.latency += 4
        stream.play(10)
        #expect(stream.pace.natural == 14)
        stream.pace.needed = 12.5
        stream.play(60)
        #expect(stream.latency == 14)
        #expect(stream.pace.goal == nil)
    }

    @Test func aStallFartherBackIsCaughtUpWith() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 12
        stream.play(80)
        stream.latency += 3
        stream.play(100)
        #expect((11.8...12.1).contains(stream.latency))
        #expect(stream.pace.natural == 10)
        #expect(stream.stops == 0)
    }

    @Test func aPictureJustPutSomewhereIsLookedAtTwice() {
        var pace = LivePace()
        pace.needed = 14
        pace.look(at: 10)
        #expect(pace.rate == 1)
        #expect(pace.natural == nil)
        pace.look(at: 10)
        #expect(pace.rate < 1)
        pace.rest()
        #expect(pace.rate == 1)
        pace.look(at: 10.1)
        #expect(pace.rate == 1)
        pace.look(at: 10.1)
        #expect(pace.rate < 1)
        #expect(pace.natural == 10)
    }

    @Test func aPicturePutWhereItBelongsStaysThere() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 12.5
        #expect(stream.pace.place() == 2.5)
        stream.latency = 12.5
        stream.play(60)
        #expect(stream.turns == 0)
        #expect(stream.latency == 12.5)
        #expect(stream.pace.natural == 10)
        stream.pace.needed = nil
        #expect(stream.pace.place() == 0)
        stream.latency = 8.5
        stream.play(60)
        #expect(stream.latency == 8.5)
        #expect(stream.pace.natural == 8.5)
    }

    @Test(arguments: 0..<40) func whateverIsAskedOfItItEndsUpThere(seed: Int) {
        var random = SeededGenerator(seed: UInt64(seed) + 7)
        var stream = Stream()
        stream.latency = .random(in: 4...20, using: &random)
        stream.nearest = stream.latency - .random(in: 0...2, using: &random)
        stream.phase = .random(in: 0..<2, using: &random)
        stream.play(10)
        let natural = stream.latency
        for _ in 0..<6 {
            stream.pace.needed = Bool.random(using: &random) ? .random(in: 2...30, using: &random) : nil
            stream.late = .random(in: 0...1.5, using: &random)
            stream.play(.random(in: 4...60, using: &random))
        }
        stream.late = 0
        stream.play(240)
        let goal = natural + min(max(0, (stream.pace.needed ?? 0) - natural), LivePace.most)
        #expect((-0.31...Self.leftover).contains(stream.latency - goal), "\(stream.latency) for \(goal)")
        #expect(stream.pace.rate == 1)
        #expect(stream.stops == 0)
    }
}

@Suite("Writing time")
struct WritingTimeTests {
    private func time(_ times: [Double], playingAt latency: Double = 10) -> WritingTime {
        times.reduce(into: WritingTime()) { $0.add($1, playingAt: latency) }
    }

    @Test func aFewLinesSayNothing() {
        #expect(time(Array(repeating: 6, count: 11)).needed == nil)
        #expect(time(Array(repeating: 6, count: 12)).needed == 6.5)
    }

    @Test func oneLateLineSaysNothing() {
        #expect(time([12] + Array(repeating: 6, count: 19)).needed == 6.5)
    }

    @Test func moreIsAskedForAsSoonAsItIsMissed() {
        var writing = time(Array(repeating: 6, count: 40))
        for _ in 0..<4 { writing.add(11, playingAt: 10) }
        #expect(writing.needed == 11.5)
    }

    @Test func lessIsAskedForOnlyWhenItIsClearlyLess() {
        var writing = time(Array(repeating: 11, count: 60))
        #expect(writing.needed == 11.5)
        for _ in 0..<50 { writing.add(6, playingAt: 12) }
        #expect(writing.needed == 11.5)
        for _ in 0..<10 { writing.add(6, playingAt: 12) }
        #expect(writing.needed == 6.5)
        for _ in 0..<60 { writing.add(5.2, playingAt: 10) }
        #expect(writing.needed == 6.5)
    }

    @Test func aLineNoWaitWouldSaveDoesNotCount() {
        #expect(time(Array(repeating: 6, count: 20) + Array(repeating: 25, count: 20)).needed == 6.5)
        #expect(time(Array(repeating: 25, count: 60)).needed == nil)
    }

    @Test func wordsReadAheadAreNeededThatMuchSoonerAtOnce() {
        var writing = time(Array(repeating: 6, count: 12))
        writing.readAhead = CaptionTrack.lead
        #expect(writing.needed == 6.5 + CaptionTrack.lead)
        for _ in 0..<60 { writing.add(6, playingAt: 10) }
        #expect(writing.needed == 6.5 + CaptionTrack.lead)
        writing.readAhead = 0
        #expect(writing.needed == 6.5)
        var unknown = WritingTime()
        unknown.readAhead = CaptionTrack.lead
        #expect(unknown.needed == nil)
    }

    @Test func aLineReadAheadThatNoWaitWouldSaveDoesNotCount() {
        var writing = time(Array(repeating: 6, count: 20))
        writing.readAhead = CaptionTrack.lead
        for _ in 0..<20 { writing.add(13, playingAt: 10) }
        #expect(writing.needed == 6.5 + CaptionTrack.lead)
        for _ in 0..<20 { writing.add(12, playingAt: 10) }
        #expect(writing.needed == 12.5 + CaptionTrack.lead)
    }

    @Test(arguments: 0..<30) func nearlyEveryLineIsInTimeForWhatIsAsked(seed: Int) {
        var random = SeededGenerator(seed: UInt64(seed) + 99)
        var writing = WritingTime(), newest: [Double] = []
        writing.readAhead = Double(seed % 3)
        for _ in 0..<200 {
            let time = Double.random(in: 2...12, using: &random)
            writing.add(time, playingAt: 10)
            newest = newest.suffix(WritingTime.window - 1) + [time]
            guard newest.count >= WritingTime.fewest, let needed = writing.needed else { continue }
            #expect(Double(newest.count { $0 + writing.readAhead <= needed }) >= 0.9 * Double(newest.count))
        }
    }
}
