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
}
