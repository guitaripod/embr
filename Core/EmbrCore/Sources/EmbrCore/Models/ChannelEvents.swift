import Foundation

public struct ChannelEvents: Sendable, Equatable, Codable {
    public let poll: LivePoll?
    public let prediction: LivePrediction?

    public init(poll: LivePoll? = nil, prediction: LivePrediction? = nil) {
        self.poll = poll
        self.prediction = prediction
    }

    public static let empty = ChannelEvents(poll: nil, prediction: nil)
}

/// Someone who put the most into a poll or a prediction: their name and what they spent (votes bought with Bits or
/// channel points, or points predicted).
public struct EventContributor: Sendable, Equatable, Codable {
    public let name: String
    public let amount: Int

    public init(name: String, amount: Int) {
        self.name = name
        self.amount = amount
    }
}

public struct LivePoll: Sendable, Equatable, Codable, Identifiable {
    public struct Choice: Sendable, Equatable, Codable {
        public let title: String
        public let votes: Int
        public let voters: Int

        public init(title: String, votes: Int, voters: Int = 0) {
            self.title = title
            self.votes = votes
            self.voters = voters
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(String.self, forKey: .title)
            votes = try container.decode(Int.self, forKey: .votes)
            voters = try container.decodeIfPresent(Int.self, forKey: .voters) ?? 0
        }
    }

    public let id: String
    public let title: String
    public let status: String
    public let endsAt: Double
    public let totalVotes: Int
    public let choices: [Choice]
    public let startedAt: Double
    public let voters: Int
    public let channelPointsCost: Int
    public let multichoice: Bool
    public let topContributor: EventContributor?

    public init(
        id: String,
        title: String,
        status: String,
        endsAt: Double,
        totalVotes: Int,
        choices: [Choice],
        startedAt: Double = 0,
        voters: Int = 0,
        channelPointsCost: Int = 0,
        multichoice: Bool = false,
        topContributor: EventContributor? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.endsAt = endsAt
        self.totalVotes = totalVotes
        self.choices = choices
        self.startedAt = startedAt
        self.voters = voters
        self.channelPointsCost = channelPointsCost
        self.multichoice = multichoice
        self.topContributor = topContributor
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        status = try container.decode(String.self, forKey: .status)
        endsAt = try container.decode(Double.self, forKey: .endsAt)
        totalVotes = try container.decode(Int.self, forKey: .totalVotes)
        choices = try container.decode([Choice].self, forKey: .choices)
        startedAt = try container.decodeIfPresent(Double.self, forKey: .startedAt) ?? 0
        voters = try container.decodeIfPresent(Int.self, forKey: .voters) ?? 0
        channelPointsCost = try container.decodeIfPresent(Int.self, forKey: .channelPointsCost) ?? 0
        multichoice = try container.decodeIfPresent(Bool.self, forKey: .multichoice) ?? false
        topContributor = try container.decodeIfPresent(EventContributor.self, forKey: .topContributor)
    }

    public var endsAtDate: Date { Date(timeIntervalSince1970: endsAt) }
    public var isActive: Bool { status == "ACTIVE" }
}

public struct LivePrediction: Sendable, Equatable, Codable, Identifiable {
    public struct Outcome: Sendable, Equatable, Codable {
        public let title: String
        public let color: String
        public let points: Int
        public let users: Int
        public let id: String
        public let topPredictors: [EventContributor]

        public init(title: String, color: String, points: Int, users: Int, id: String = "", topPredictors: [EventContributor] = []) {
            self.title = title
            self.color = color
            self.points = points
            self.users = users
            self.id = id
            self.topPredictors = topPredictors
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(String.self, forKey: .title)
            color = try container.decode(String.self, forKey: .color)
            points = try container.decode(Int.self, forKey: .points)
            users = try container.decode(Int.self, forKey: .users)
            id = try container.decodeIfPresent(String.self, forKey: .id) ?? ""
            topPredictors = try container.decodeIfPresent([EventContributor].self, forKey: .topPredictors) ?? []
        }
    }

    public let id: String
    public let title: String
    public let status: String
    public let locksAt: Double
    public let outcomes: [Outcome]
    public let createdAt: Double
    public let createdBy: String?
    public let winningOutcomeID: String?

    public init(
        id: String,
        title: String,
        status: String,
        locksAt: Double,
        outcomes: [Outcome],
        createdAt: Double = 0,
        createdBy: String? = nil,
        winningOutcomeID: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.locksAt = locksAt
        self.outcomes = outcomes
        self.createdAt = createdAt
        self.createdBy = createdBy
        self.winningOutcomeID = winningOutcomeID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        status = try container.decode(String.self, forKey: .status)
        locksAt = try container.decode(Double.self, forKey: .locksAt)
        outcomes = try container.decode([Outcome].self, forKey: .outcomes)
        createdAt = try container.decodeIfPresent(Double.self, forKey: .createdAt) ?? 0
        createdBy = try container.decodeIfPresent(String.self, forKey: .createdBy)
        winningOutcomeID = try container.decodeIfPresent(String.self, forKey: .winningOutcomeID)
    }

    public var locksAtDate: Date { Date(timeIntervalSince1970: locksAt) }
    public var isLocked: Bool { status == "LOCKED" || status == "RESOLVE_PENDING" }
    public var totalPoints: Int { outcomes.reduce(0) { $0 + $1.points } }
    public var totalUsers: Int { outcomes.reduce(0) { $0 + $1.users } }
}
