import Foundation
import Testing
@testable import EmbrCore

@Suite("EventTally")
struct EventTallyTests {
    private func poll(status: String = "ACTIVE", votes: [Int], endsAt: Double = 200, startedAt: Double = 80) -> LivePoll {
        LivePoll(id: "p", title: "Next?", status: status, endsAt: endsAt, totalVotes: votes.reduce(0, +),
                 choices: votes.enumerated().map { .init(title: "C\($0.offset)", votes: $0.element) }, startedAt: startedAt)
    }

    private func prediction(status: String = "ACTIVE", points: [Int], winner: String? = nil) -> LivePrediction {
        LivePrediction(id: "e", title: "Win?", status: status, locksAt: 200,
                       outcomes: points.enumerated().map { .init(title: "O\($0.offset)", color: $0.offset == 0 ? "BLUE" : "PINK", points: $0.element, users: 1, id: "o\($0.offset)") },
                       createdAt: 100, winningOutcomeID: winner)
    }

    @Test("Whole percents always add up to 100 and lean on the largest remainders", arguments: [
        ([1, 1, 1], [34, 33, 33]),
        ([0, 0], [0, 0]),
        ([2, 5, 0], [29, 71, 0]),
        ([1, 2, 3, 4, 5, 6, 7], [4, 7, 11, 14, 18, 21, 25]),
    ])
    func wholePercents(counts: [Int], expected: [Int]) {
        #expect(EventTally.wholePercents(counts) == expected)
    }

    @Test("Generated counts always read as whole percents adding to 100, each within one of the exact share")
    func wholePercentsProperty() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<2_000 {
            let counts = (0..<Int.random(in: 1...10, using: &generator)).map { _ in Int.random(in: 0...50_000, using: &generator) }
            let percents = EventTally.wholePercents(counts)
            let total = counts.reduce(0, +)
            guard total > 0 else { continue }
            #expect(percents.reduce(0, +) == 100)
            for (count, percent) in zip(counts, percents) {
                #expect(abs(Double(percent) - Double(count) * 100 / Double(total)) < 1)
            }
        }
    }

    @Test("A running poll is open until its clock runs out, then closing, and a finished one names its winners, ties included")
    func pollPhases() {
        #expect(EventTally.tally(poll: poll(votes: [3, 5]), now: 150).phase == .open)
        #expect(EventTally.tally(poll: poll(votes: [3, 5]), now: 200).phase == .closing)
        let ended = EventTally.tally(poll: poll(status: "COMPLETED", votes: [5, 2, 5]), now: 300)
        #expect(ended.phase == .ended)
        #expect(ended.winners.map(\.title) == ["C0", "C2"])
        #expect(EventTally.tally(poll: poll(status: "TERMINATED", votes: [0, 0]), now: 300).winners.isEmpty)
        #expect(EventTally.tally(poll: poll(votes: [5, 2, 5]), now: 150).winners.isEmpty)
    }

    @Test("A prediction reads its return per point, locks, resolves to its winning outcome and can be cancelled")
    func predictionPhases() {
        let open = EventTally.tally(prediction: prediction(points: [300, 100]), now: 150)
        #expect(open.phase == .open)
        #expect(open.rows.map(\.ratio) == [400.0 / 300.0, 4])
        #expect(open.rows.map(\.percent) == [75, 25])
        #expect(open.leaders.map(\.title) == ["O0"])
        #expect(EventTally.tally(prediction: prediction(points: [0, 10]), now: 150).rows[0].ratio == nil)
        #expect(EventTally.tally(prediction: prediction(status: "LOCKED", points: [1, 1]), now: 150).phase == .locked)
        #expect(EventTally.tally(prediction: prediction(status: "RESOLVE_PENDING", points: [1, 1]), now: 150).phase == .locked)
        let resolved = EventTally.tally(prediction: prediction(status: "RESOLVED", points: [300, 100], winner: "o1"), now: 300)
        #expect(resolved.phase == .ended)
        #expect(resolved.winners.map(\.title) == ["O1"])
        #expect(EventTally.tally(prediction: prediction(status: "CANCELED", points: [1, 1]), now: 150).phase == .cancelled)
    }

    @Test("A running event is shown before a finished one, and a prediction before a poll in the same state")
    func choosesWhatToShow() {
        let finishedPoll = poll(status: "COMPLETED", votes: [1])
        let runningPoll = poll(votes: [1])
        let runningPrediction = prediction(points: [1, 1])
        let resolved = prediction(status: "RESOLVED", points: [1, 1], winner: "o0")
        #expect(EventTally.make(.init(poll: finishedPoll, prediction: runningPrediction), now: 150)?.kind == .prediction)
        #expect(EventTally.make(.init(poll: runningPoll, prediction: resolved), now: 150)?.kind == .poll)
        #expect(EventTally.make(.init(poll: runningPoll, prediction: runningPrediction), now: 150)?.kind == .prediction)
        #expect(EventTally.make(.init(poll: runningPoll), now: 150)?.kind == .poll)
        #expect(EventTally.make(.empty, now: 150) == nil)
    }

    @Test("The clock reads whole seconds left and the share of the window still to come")
    func clock() {
        let tally = EventTally.tally(poll: poll(votes: [1], endsAt: 200, startedAt: 80), now: 140)
        #expect(tally.secondsLeft(now: 140) == 60)
        #expect(tally.secondsLeft(now: 199.2) == 1)
        #expect(tally.secondsLeft(now: 260) == 0)
        #expect(tally.remainingFraction(now: 140) == 0.5)
        #expect(EventTally.tally(poll: poll(votes: [1], startedAt: 0), now: 140).remainingFraction(now: 140) == nil)
    }

    @Test("Changes name each row's gain, the one surging, and when the lead passes")
    func changes() {
        let before = EventTally.tally(poll: poll(votes: [10, 8, 1]), now: 150)
        let after = EventTally.tally(poll: poll(votes: [10, 14, 2]), now: 155)
        let changes = after.changes(since: before)
        #expect(changes.gains == [0, 6, 1])
        #expect(changes.surging == 1)
        #expect(changes.leadChanged)
        #expect(!changes.phaseChanged)
        #expect(!after.changes(since: after).leadChanged)
        #expect(after.changes(since: after).surging == nil)
        #expect(after.changes(since: nil).gains == [0, 0, 0])
        let tieBreak = EventTally.tally(poll: poll(votes: [10, 10, 1]), now: 155)
        #expect(!tieBreak.changes(since: before).leadChanged)
    }
}

@Suite("EventHistory")
struct EventHistoryTests {
    private func tally(_ votes: [Int], id: String = "p") -> EventTally {
        EventTally.tally(poll: LivePoll(id: id, title: "T", status: "ACTIVE", endsAt: 0, totalVotes: votes.reduce(0, +),
                                        choices: votes.map { .init(title: "c", votes: $0) }), now: 0)
    }

    @Test("A run of unchanged shares keeps only its first and newest sample, and a new event starts over")
    func recordsChanges() {
        var history = EventHistory()
        history.record(tally([1, 1]), at: 0)
        history.record(tally([2, 2]), at: 5)
        history.record(tally([3, 3]), at: 10)
        history.record(tally([4, 4]), at: 15)
        #expect(history.samples.map(\.time) == [0, 15])
        history.record(tally([4, 6]), at: 20)
        #expect(history.samples.count == 3)
        history.record(tally([1], id: "q"), at: 25)
        #expect(history.eventID == "q")
        #expect(history.samples.map(\.time) == [25])
    }

    @Test("A long event stays within its limit and keeps its first and newest samples")
    func bounded() {
        var history = EventHistory(limit: 20)
        for step in 0..<1_000 { history.record(tally([step, step % 7]), at: Double(step)) }
        #expect(history.samples.count <= 20)
        #expect(history.samples.first?.time == 0)
        #expect(history.samples.last?.time == 999)
        #expect(history.samples.map(\.time) == history.samples.map(\.time).sorted())
    }
}

@Suite("EventCardPolicy")
struct EventCardPolicyTests {
    private func tally(_ id: String = "p", status: String = "ACTIVE") -> EventTally {
        EventTally.tally(poll: LivePoll(id: id, title: "T", status: status, endsAt: 1_000, totalVotes: 1,
                                        choices: [.init(title: "c", votes: 1)]), now: 0)
    }

    @Test("A new poll opens, folds into the pill after its moment, and a tap opens it again until folded by hand")
    func opensThenFolds() {
        var policy = EventCardPolicy()
        policy.send(.tally(tally()), now: 0)
        #expect(policy.presentation == .open)
        policy.send(.tick, now: EventCardPolicy.openSeconds - 1)
        #expect(policy.presentation == .open)
        policy.send(.tick, now: EventCardPolicy.openSeconds)
        #expect(policy.presentation == .pill)
        policy.send(.open, now: 20)
        policy.send(.tick, now: 500)
        #expect(policy.presentation == .open)
        policy.send(.fold, now: 501)
        #expect(policy.presentation == .pill)
        policy.send(.tally(tally()), now: 502)
        #expect(policy.presentation == .pill)
    }

    @Test("Closing hides the event for good, through its result, and the next event arrives as usual")
    func dismissSticks() {
        var policy = EventCardPolicy()
        policy.send(.tally(tally()), now: 0)
        policy.send(.dismiss, now: 1)
        #expect(policy.presentation == .hidden)
        policy.send(.tally(tally()), now: 5)
        policy.send(.tally(tally(status: "COMPLETED")), now: 6)
        #expect(policy.presentation == .hidden)
        policy.send(.tally(tally("next")), now: 7)
        #expect(policy.presentation == .open)
    }

    @Test("A result opens the card and it leaves by itself once the result has been up for its moment")
    func resultLeaves() {
        var policy = EventCardPolicy()
        policy.send(.tally(tally()), now: 0)
        policy.send(.tick, now: 30)
        #expect(policy.presentation == .pill)
        policy.send(.tally(tally(status: "COMPLETED")), now: 40)
        #expect(policy.presentation == .open)
        policy.send(.tally(tally(status: "COMPLETED")), now: 45)
        policy.send(.tick, now: 40 + EventCardPolicy.resultSeconds - 1)
        #expect(policy.presentation == .open)
        policy.send(.tick, now: 40 + EventCardPolicy.resultSeconds)
        #expect(policy.presentation == .hidden)
        policy.send(.tally(tally(status: "COMPLETED")), now: 60)
        #expect(policy.presentation == .hidden)
    }

    @Test("Opening the page on a finished poll shows its result once")
    func arrivesFinished() {
        var policy = EventCardPolicy()
        policy.send(.tally(tally(status: "COMPLETED")), now: 0)
        #expect(policy.presentation == .open)
        #expect(policy.leavesAt == EventCardPolicy.resultSeconds)
    }

    @Test("Pill arrivals never open by themselves, off shows nothing, and turning it back on brings the running event as a pill")
    func arrivals() {
        var pill = EventCardPolicy(arrival: .pill)
        pill.send(.tally(tally()), now: 0)
        #expect(pill.presentation == .pill)
        pill.send(.tally(tally(status: "COMPLETED")), now: 5)
        #expect(pill.presentation == .pill)

        var off = EventCardPolicy(arrival: .off)
        off.send(.tally(tally()), now: 0)
        #expect(off.presentation == .hidden)
        off.send(.arrival(.open), now: 1)
        #expect(off.presentation == .pill)
        off.send(.arrival(.off), now: 2)
        #expect(off.presentation == .hidden)
    }

    @Test("The event ending without a result hides the card and forgets it")
    func eventGone() {
        var policy = EventCardPolicy()
        policy.send(.tally(tally()), now: 0)
        policy.send(.tally(nil), now: 1)
        #expect(policy.presentation == .hidden)
        #expect(policy.eventID == nil)
    }
}
