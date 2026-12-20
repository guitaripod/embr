import Foundation

/// A channel's poll or prediction as the channel page shows it: where it stands in its life, each choice's share in
/// whole percents that add up to 100, the leader, the winner once there is one, and for a prediction the return on a
/// point. Built from `ChannelEvents` at a moment, so the same data reads the same everywhere.
public nonisolated struct EventTally: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case poll
        case prediction
    }

    public enum Phase: Sendable, Equatable {
        /// Taking votes or points, with time left on the clock.
        case open
        /// The clock ran out and Twitch has not closed it yet.
        case closing
        /// A prediction that takes no more points and waits for the streamer to pick the outcome.
        case locked
        /// Finished, with its result.
        case ended
        /// A prediction the streamer cancelled; every point goes back.
        case cancelled

        public var isFinal: Bool { self == .ended || self == .cancelled }
    }

    public struct Row: Sendable, Equatable {
        public let title: String
        /// Votes for a poll, points for a prediction.
        public let count: Int
        /// The people behind `count`: voters, or predictors.
        public let people: Int
        public let percent: Int
        /// `count` over the total, 0 when nothing has come in.
        public let share: Double
        /// What one point returns if this outcome wins, as Twitch's 1:x ratio; nil for a poll or an outcome nobody chose.
        public let ratio: Double?
        public let color: String?
        public let isLeader: Bool
        public let isWinner: Bool
        public let topContributors: [EventContributor]
    }

    public let kind: Kind
    public let id: String
    public let title: String
    public let phase: Phase
    public let rows: [Row]
    public let total: Int
    public let people: Int
    public let startsAt: Double
    public let deadline: Double
    public let channelPointsCost: Int
    public let multichoice: Bool
    public let createdBy: String?
    public let topContributor: EventContributor?

    /// The tally of whichever event the page should show: a running one before a finished one, and a prediction before
    /// a poll when both are in the same state. Nil when the channel has neither.
    public static func make(_ events: ChannelEvents, now: Double) -> EventTally? {
        let poll = events.poll.map { tally(poll: $0, now: now) }
        let prediction = events.prediction.map { tally(prediction: $0, now: now) }
        switch (poll, prediction) {
        case let (poll?, prediction?):
            return poll.phase.isFinal && !prediction.phase.isFinal ? prediction
                : prediction.phase.isFinal && !poll.phase.isFinal ? poll
                : prediction
        case let (poll, prediction):
            return prediction ?? poll
        }
    }

    public static func tally(poll: LivePoll, now: Double) -> EventTally {
        let phase: Phase
        switch poll.status {
        case "ACTIVE": phase = poll.endsAt > 0 && now >= poll.endsAt ? .closing : .open
        default: phase = .ended
        }
        let counts = poll.choices.map(\.votes)
        let total = counts.reduce(0, +)
        let percents = wholePercents(counts)
        let top = counts.max() ?? 0
        let rows = poll.choices.enumerated().map { index, choice in
            Row(
                title: choice.title,
                count: choice.votes,
                people: choice.voters,
                percent: percents[index],
                share: total > 0 ? Double(choice.votes) / Double(total) : 0,
                ratio: nil,
                color: nil,
                isLeader: top > 0 && choice.votes == top,
                isWinner: phase == .ended && top > 0 && choice.votes == top,
                topContributors: []
            )
        }
        return EventTally(
            kind: .poll,
            id: poll.id,
            title: poll.title,
            phase: phase,
            rows: rows,
            total: total,
            people: poll.voters,
            startsAt: poll.startedAt,
            deadline: poll.endsAt,
            channelPointsCost: poll.channelPointsCost,
            multichoice: poll.multichoice,
            createdBy: nil,
            topContributor: poll.topContributor
        )
    }

    public static func tally(prediction: LivePrediction, now: Double) -> EventTally {
        let phase: Phase
        switch prediction.status {
        case "ACTIVE": phase = prediction.locksAt > 0 && now >= prediction.locksAt ? .closing : .open
        case "RESOLVED": phase = .ended
        case "CANCELED", "CANCEL_PENDING": phase = .cancelled
        default: phase = .locked
        }
        let counts = prediction.outcomes.map(\.points)
        let total = counts.reduce(0, +)
        let percents = wholePercents(counts)
        let top = counts.max() ?? 0
        let rows = prediction.outcomes.enumerated().map { index, outcome in
            Row(
                title: outcome.title,
                count: outcome.points,
                people: outcome.users,
                percent: percents[index],
                share: total > 0 ? Double(outcome.points) / Double(total) : 0,
                ratio: outcome.points > 0 ? Double(total) / Double(outcome.points) : nil,
                color: outcome.color,
                isLeader: top > 0 && outcome.points == top,
                isWinner: phase == .ended && !outcome.id.isEmpty && outcome.id == prediction.winningOutcomeID,
                topContributors: outcome.topPredictors
            )
        }
        return EventTally(
            kind: .prediction,
            id: prediction.id,
            title: prediction.title,
            phase: phase,
            rows: rows,
            total: total,
            people: prediction.totalUsers,
            startsAt: prediction.createdAt,
            deadline: prediction.locksAt,
            channelPointsCost: 0,
            multichoice: false,
            createdBy: prediction.createdBy,
            topContributor: prediction.outcomes.flatMap(\.topPredictors).max { $0.amount < $1.amount }
        )
    }

    /// Whole seconds left on the clock, 0 once it has run out or when the end is unknown.
    public func secondsLeft(now: Double) -> Int {
        guard deadline > 0 else { return 0 }
        return max(0, Int((deadline - now).rounded(.up)))
    }

    /// How much of the voting window is still to come, from 1 at the start to 0 at the deadline; nil when either end is
    /// unknown or the window is no longer open.
    public func remainingFraction(now: Double) -> Double? {
        guard phase == .open, startsAt > 0, deadline > startsAt else { return nil }
        return min(1, max(0, (deadline - now) / (deadline - startsAt)))
    }

    /// The rows that lead, in their order; empty while nothing has come in.
    public var leaders: [Row] { rows.filter(\.isLeader) }

    /// The rows that won, in their order; empty until the result is in.
    public var winners: [Row] { rows.filter(\.isWinner) }

    /// What changed since the last tally of the same event: each row's gain and whether the lead passed to another row.
    /// Nothing changed against a different event or none.
    public func changes(since previous: EventTally?) -> Changes {
        guard let previous, previous.id == id, previous.rows.count == rows.count else {
            return Changes(gains: Array(repeating: 0, count: rows.count), leadChanged: false, phaseChanged: false)
        }
        let gains = zip(rows, previous.rows).map { max(0, $0.count - $1.count) }
        let before = Set(previous.rows.indices.filter { previous.rows[$0].isLeader })
        let after = Set(rows.indices.filter { rows[$0].isLeader })
        return Changes(
            gains: gains,
            leadChanged: !before.isEmpty && !after.isEmpty && before.isDisjoint(with: after),
            phaseChanged: previous.phase != phase
        )
    }

    public struct Changes: Sendable, Equatable {
        public let gains: [Int]
        public let leadChanged: Bool
        public let phaseChanged: Bool

        /// The row that gained the most since the last look, when one gained more than every other.
        public var surging: Int? {
            guard let top = gains.max(), top > 0, gains.filter({ $0 == top }).count == 1 else { return nil }
            return gains.firstIndex(of: top)
        }
    }

    /// Whole percents that add up to exactly 100 (largest remainder), so three equal choices read 34, 33, 33 rather
    /// than 33, 33, 33; all zero when nothing has come in.
    public static func wholePercents(_ counts: [Int]) -> [Int] {
        let total = counts.reduce(0, +)
        guard total > 0 else { return counts.map { _ in 0 } }
        let exact = counts.map { Double($0) * 100 / Double(total) }
        var whole = exact.map { Int($0.rounded(.down)) }
        let short = 100 - whole.reduce(0, +)
        let order = exact.indices.sorted { lhs, rhs in
            let left = exact[lhs] - Double(whole[lhs])
            let right = exact[rhs] - Double(whole[rhs])
            return left != right ? left > right : lhs < rhs
        }
        for index in order.prefix(short) { whole[index] += 1 }
        return whole
    }
}
