import Foundation
import Testing
@testable import EmbrCore

@Suite("TVSupply")
struct TVSupplyTests {
    @Test("A TV that gets on with nothing ends at what any receiver opens")
    func ladder() {
        #expect(TVSupply.asPlayed.next(playingHyper: true) == .standard)
        #expect(TVSupply.asPlayed.next(playingHyper: false) == .worker)
        #expect(TVSupply.standard.next(playingHyper: false) == .worker)
        #expect(TVSupply.worker.next(playingHyper: false) == nil)
    }

    @Test("A TV that never begins refuses, one that begins late does not")
    func refusal() {
        var watch = TVWatch()
        #expect(stride(from: 0.0, to: 12, by: 2).allSatisfy { watch.look(at: $0, isPlaying: false, isAsked: true) == .fine })
        #expect(watch.look(at: 12, isPlaying: false, isAsked: true) == .refused)
        var late = TVWatch()
        _ = late.look(at: 0, isPlaying: false, isAsked: true)
        _ = late.look(at: 10, isPlaying: true, isAsked: true)
        _ = late.look(at: 12, isPlaying: true, isAsked: true)
        #expect(late.hasBegun)
        #expect(stride(from: 14.0, to: 60, by: 2).allSatisfy { late.look(at: $0, isPlaying: false, isAsked: true) != .refused })
    }

    @Test("Time the viewer has it paused, or an ad is on, counts for nothing")
    func pausesDoNotCount() {
        var watch = TVWatch()
        _ = watch.look(at: 0, isPlaying: false, isAsked: true)
        #expect(watch.look(at: 100, isPlaying: false, isAsked: false) == .fine)
        #expect(watch.look(at: 102, isPlaying: false, isAsked: true) == .fine)
    }

    @Test("Three stops in three minutes are too many, three in an hour are not")
    func stops() {
        func verdicts(every gap: Double) -> [TVWatch.Verdict] {
            var watch = TVWatch()
            return (0..<4).flatMap { round -> [TVWatch.Verdict] in
                let at = Double(round) * gap
                return [0.0, 2, 4].map { watch.look(at: at + $0, isPlaying: true, isAsked: true) } + [watch.look(at: at + 6, isPlaying: false, isAsked: true)]
            }
        }
        #expect(verdicts(every: 30).contains(.keepsStopping))
        #expect(!verdicts(every: 1200).contains(.keepsStopping))
    }

    @Test("A TV that stops once and for all does not get on with what it has either")
    func stopsForGood() {
        var watch = TVWatch()
        for at in stride(from: 0.0, through: 60, by: 2) { _ = watch.look(at: at, isPlaying: true, isAsked: true) }
        #expect(stride(from: 62.0, to: 92, by: 2).allSatisfy { watch.look(at: $0, isPlaying: false, isAsked: true) == .fine })
        #expect(watch.look(at: 92, isPlaying: false, isAsked: true) == .keepsStopping)
    }

    /// Runs a TV that is `latency(at:moves)` behind live for a while and returns what was done when.
    private func run(
        _ seconds: Double, pieces length: Double = 2, playsHyper: Bool = false, latency: (Double, [TVCatchUp.Move]) -> Double?
    ) -> [(Double, TVCatchUp.Move)] {
        var catchUp = TVCatchUp(playsHyper: playsHyper), moves: [(Double, TVCatchUp.Move)] = []
        for at in stride(from: 0, to: seconds, by: 2) {
            catchUp.expect(piecesOf: length)
            if let move = catchUp.look(at: at, latency: latency(at, moves.map(\.1))) { moves.append((at, move)) }
        }
        return moves
    }

    @Test("A TV left 28 seconds behind is brought back once, within a quarter of a minute")
    func bringsBack() {
        let moves = run(900) { at, moves in at < 100 ? 9 : moves.isEmpty ? 27.9 : 9 }
        #expect(moves.map(\.1) == [.jump])
        #expect(moves[0].0 <= 115)
    }

    @Test("Where a jump does nothing it begins again, and where that does nothing either it lets the TV be")
    func givesUp() {
        #expect(run(3600) { _, _ in 24 }.map(\.1) == [.jump, .restart])
        #expect(run(600) { _, moves in moves.contains(.restart) ? 9 : 24 }.map(\.1) == [.jump, .restart])
    }

    @Test("It leaves a TV at its own place alone, and one that is late for a moment")
    func leavesAlone() {
        #expect(run(600) { at, _ in 8 + 2 * sin(at) }.isEmpty)
        #expect(run(600) { at, _ in at.truncatingRemainder(dividingBy: 60) < 8 ? 25 : 9 }.isEmpty)
        #expect(run(600) { _, _ in nil }.isEmpty)
    }

    @Test("A stream in pieces of four seconds plays farther behind, and that is not being late")
    func longPieces() {
        #expect(run(600, pieces: 4.167) { _, _ in 18.5 }.isEmpty)
        #expect(run(600, pieces: 4.167, playsHyper: true) { _, _ in 13.7 }.isEmpty)
        #expect(run(600, pieces: 4.167) { _, moves in moves.isEmpty ? 40 : 18.5 }.map(\.1) == [.jump])
        #expect(run(600, playsHyper: true) { _, moves in moves.isEmpty ? 13.7 : 4 }.map(\.1) == [.jump])
    }

    @Test("A TV that was let be is brought back again once it has been at its own place")
    func startsOver() {
        let moves = run(900) { at, _ in at < 120 ? 24 : at < 400 ? 9 : 24 }
        #expect(moves.map(\.1) == [.jump, .restart, .jump, .restart])
    }

    @Test("A weak network is never jumped about more than about once in half a minute")
    func neverFrantic() {
        let moves = run(3600) { at, moves in at.truncatingRemainder(dividingBy: 40) < 20 ? 30 : 9 }
        #expect(zip(moves, moves.dropFirst()).allSatisfy { $1.0 - $0.0 >= TVCatchUp.settling })
    }
}
