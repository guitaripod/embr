import Foundation
import Testing
@testable import EmbrCore

@Suite("The picture's clock")
struct PictureClockTests {
    private static let playing = PictureClock.Motion(rate: 1, isPlaying: true)
    private static let slower = PictureClock.Motion(rate: 0.95, isPlaying: true)
    private static let paused = PictureClock.Motion(rate: 0, isPlaying: false)
    private static let start = Date(timeIntervalSince1970: 1_798_000_000)

    /// A player whose picture at `position` was filmed `position` seconds after the start, and which counts how often it
    /// is asked.
    private final class Player {
        var position = 0.0
        var gap = 0.0
        var asked = 0

        func date() -> Date? {
            asked += 1
            return PictureClockTests.start.addingTimeInterval(position + gap)
        }
    }

    private func read(_ clock: inout PictureClock, _ player: Player, _ motion: PictureClock.Motion, at now: Double) -> Double? {
        clock.date(in: motion, now: now, position: { player.position }, ask: player.date)?.timeIntervalSince(Self.start)
    }

    @Test("A picture that plays on is asked for every time")
    func asksWhileNothingChanges() {
        var clock = PictureClock()
        let player = Player()
        for step in 0..<20 {
            player.position = Double(step) * 0.5
            #expect(read(&clock, player, Self.playing, at: 10 + Double(step) * 0.5) == player.position)
        }
        #expect(player.asked == 20)
    }

    @Test("After a change of speed or a pause the player is left alone and the answer stays right", arguments: [slower, paused])
    func leavesAPlayerThatSettlesAlone(_ motion: PictureClock.Motion) {
        var clock = PictureClock()
        let player = Player()
        player.position = 100
        _ = read(&clock, player, Self.playing, at: 50)
        player.asked = 0
        for step in 0..<4 {
            player.position += Double(motion.rate) * 0.1
            #expect(abs((read(&clock, player, motion, at: 51 + Double(step) * 0.1) ?? 0) - player.position) < 0.000_001)
        }
        #expect(player.asked == 0)
        #expect(read(&clock, player, motion, at: 51.01 + PictureClock.settling) == player.position)
        #expect(player.asked == 1)
    }

    @Test("Each further change has the player left alone again")
    func everyChangeCounts() {
        var clock = PictureClock()
        let player = Player()
        _ = read(&clock, player, Self.playing, at: 1)
        player.asked = 0
        _ = read(&clock, player, Self.slower, at: 2)
        _ = read(&clock, player, Self.playing, at: 2.3)
        _ = read(&clock, player, Self.playing, at: 2.6)
        #expect(player.asked == 0)
        _ = read(&clock, player, Self.playing, at: 2.8)
        #expect(player.asked == 1)
    }

    @Test("The first picture is asked for at once, there is nothing to count from")
    func asksForTheFirst() {
        var clock = PictureClock()
        let player = Player()
        player.position = 7
        #expect(read(&clock, player, Self.playing, at: 3) == 7)
        #expect(player.asked == 1)
    }

    @Test("A jump beyond a gap in the stream is right as soon as it has landed")
    func jumpsOverAGap() {
        var clock = PictureClock()
        let player = Player()
        player.position = 40
        _ = read(&clock, player, Self.playing, at: 5)
        _ = read(&clock, player, Self.playing, at: 6)
        player.asked = 0
        clock.settle(from: 7)
        #expect(read(&clock, player, Self.playing, at: 7.05) == 40)
        #expect(player.asked == 0)
        player.position = 20
        player.gap = -90
        clock.forget()
        #expect(read(&clock, player, Self.playing, at: 7.2) == -70)
        #expect(player.asked == 1)
    }

    @Test("A player that says nothing is asked again, and one without a position too")
    func asksOnWhenNothingIsKnown() {
        var clock = PictureClock()
        var asked = 0
        for step in 0..<3 {
            #expect(clock.date(in: Self.playing, now: Double(step) * 0.1, position: { 0 }, ask: { asked += 1; return nil }) == nil)
        }
        #expect(asked == 3)
        let player = Player()
        _ = read(&clock, player, Self.playing, at: 9)
        player.position = .nan
        #expect(clock.date(in: Self.slower, now: 9.1, position: { .nan }, ask: { Self.start }) == Self.start)
    }

    @Test("A date that stands still while the picture moves is counted on from, until there is a new one")
    func countsOnFromADateThatStandsStill() {
        var clock = PictureClock()
        let player = Player()
        player.position = 73
        #expect(read(&clock, player, Self.playing, at: 1) == 73)
        for step in 1...30 {
            player.position = 73 + Double(step) * 2
            player.gap = -Double(step) * 2
            #expect(read(&clock, player, Self.playing, at: 1 + Double(step) * 2) == player.position)
        }
        player.position = 140
        player.gap = -5
        #expect(read(&clock, player, Self.playing, at: 68) == 135)
        #expect(read(&clock, player, Self.playing, at: 70) == 135)
    }

    @Test("A jump while the date stands still is counted as well")
    func countsAJumpUnderADateThatStandsStill() {
        var clock = PictureClock()
        let player = Player()
        player.position = 50
        _ = read(&clock, player, Self.playing, at: 1)
        player.position = 52
        player.gap = -2
        _ = read(&clock, player, Self.playing, at: 3)
        clock.settle(from: 4)
        player.position = 70
        player.gap = -20
        #expect(read(&clock, player, Self.playing, at: 4.1) == 70)
        #expect(read(&clock, player, Self.playing, at: 6) == 70)
    }

    @Test("Another screen counts from elsewhere, so what was said before it says nothing")
    func startsAnewOnAnotherScreen() {
        var clock = PictureClock()
        let player = Player()
        player.position = 56
        _ = read(&clock, player, Self.playing, at: 1)
        clock.changeScreen()
        player.position = 21
        player.gap = 35
        #expect(read(&clock, player, Self.playing, at: 3) == nil)
        clock.changeScreen()
        #expect(read(&clock, player, Self.playing, at: 3.5) == nil)
        player.position = 23
        #expect(read(&clock, player, Self.playing, at: 5) == 58)
        player.position = 25
        player.gap = 33
        #expect(read(&clock, player, Self.playing, at: 7) == 60)
    }
}
