import Foundation
import Testing
@testable import EmbrCore

@Suite("Live pace")
struct LivePaceTests {
    /// A stream that plays `latency` seconds behind live at the pace it is told, looked at every two seconds.
    private struct Stream {
        var pace = LivePace()
        var latency = 10.0
        var nearest = 10.0
        var turns = 0

        mutating func play(_ seconds: Double, jitter: Double = 0) {
            for look in 0..<Int(seconds / 2) {
                latency += (1 - pace.rate) * 2
                let before = pace.rate
                pace.look(at: latency + (look.isMultiple(of: 2) ? jitter : -jitter), nearest: nearest)
                if pace.rate != before { turns += 1 }
            }
        }
    }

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

    @Test func itGivesBackWhatItTook() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 13
        stream.play(80)
        stream.pace.needed = nil
        stream.play(10)
        #expect(stream.pace.rate > 1)
        #expect(stream.pace.goal == 10)
        stream.play(80)
        #expect((9.8...10.1).contains(stream.latency))
        #expect(stream.pace.rate == 1)
        #expect(stream.pace.goal == nil)
    }

    @Test func aSmallerNeedGivesBackAPart() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 14
        stream.play(100)
        stream.pace.needed = 12
        stream.play(100)
        #expect((11.8...12.1).contains(stream.latency))
        #expect(stream.pace.added == 2)
    }

    @Test func itDoesNotHurryPastWhereTheStreamComesInNow() {
        var stream = Stream()
        stream.play(10)
        stream.pace.needed = 14
        stream.play(100)
        stream.nearest = 12.5
        stream.pace.needed = nil
        stream.play(200)
        #expect((12.3...12.6).contains(stream.latency))
        #expect(stream.pace.rate == 1)
        #expect(stream.pace.goal == nil)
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
        stream.nearest = stream.latency
        stream.play(10)
        let natural = stream.latency
        for _ in 0..<6 {
            stream.pace.needed = Bool.random(using: &random) ? .random(in: 2...30, using: &random) : nil
            stream.play(.random(in: 4...60, using: &random))
        }
        stream.play(240)
        let goal = natural + min(max(0, (stream.pace.needed ?? 0) - natural), LivePace.most)
        #expect(abs(stream.latency - goal) <= 0.31, "\(stream.latency) for \(goal)")
        #expect(stream.pace.rate == 1)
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

    @Test(arguments: 0..<30) func nearlyEveryLineIsInTimeForWhatIsAsked(seed: Int) {
        var random = SeededGenerator(seed: UInt64(seed) + 99)
        var writing = WritingTime(), newest: [Double] = []
        for _ in 0..<200 {
            let time = Double.random(in: 2...14, using: &random)
            writing.add(time, playingAt: 10)
            newest = newest.suffix(WritingTime.window - 1) + [time]
            guard newest.count >= WritingTime.fewest, let needed = writing.needed else { continue }
            #expect(Double(newest.count { $0 <= needed }) >= 0.9 * Double(newest.count))
        }
    }
}
