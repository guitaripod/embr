import Foundation
import Testing
@testable import EmbrCore

struct ClipWatchTallyTests {
    private func play(_ tally: inout ClipWatchTally, _ clip: String, from start: Double, to end: Double, duration: Double) {
        var time = start
        while time <= end + 0.0001 {
            tally.note(clipID: clip, current: time, duration: duration)
            time += 0.05
        }
    }

    @Test func aClipLeftAfterThreeSecondsCountsThreeSecondsAndIsNotCompleted() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 3, duration: 30)
        let watch = tally.take("a")
        #expect(abs(watch.seconds - 3) < 0.11)
        #expect(!watch.completed)
    }

    @Test func playingToTheEndCompletesIt() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 29.9, duration: 30)
        let watch = tally.take("a")
        #expect(watch.completed)
        #expect(abs(watch.seconds - 29.9) < 0.11)
    }

    @Test func aLoopCompletesItAndTheSecondsStopAtTheLength() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 9.9, duration: 10)
        play(&tally, "a", from: 0, to: 9.9, duration: 10)
        let watch = tally.take("a")
        #expect(watch.completed)
        #expect(watch.seconds <= 10)
    }

    @Test func aSeekIsNotWatching() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 1, duration: 60)
        tally.note(clipID: "a", current: 45, duration: 60)
        play(&tally, "a", from: 45, to: 46, duration: 60)
        let watch = tally.take("a")
        #expect(abs(watch.seconds - 2) < 0.15)
        #expect(!watch.completed)
    }

    @Test func aSeekToTheEndDoesNotCompleteIt() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 1, duration: 60)
        tally.note(clipID: "a", current: 59.95, duration: 60)
        #expect(!tally.take("a").completed)
    }

    @Test func clipsAreKeptApartAndTakingForgets() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 2, duration: 30)
        play(&tally, "b", from: 0, to: 5, duration: 30)
        #expect(abs(tally.take("a").seconds - 2) < 0.11)
        #expect(tally.take("a").seconds == 0)
        #expect(abs(tally.take("b").seconds - 5) < 0.11)
    }

    @Test func aClipWithNoLengthIsNeverCompleted() {
        var tally = ClipWatchTally()
        play(&tally, "a", from: 0, to: 2, duration: 0)
        #expect(!tally.take("a").completed)
    }
}
