import Foundation

/// Reads a channel's running poll and prediction straight from Twitch's GQL, both in one batched request, by the same
/// rules as the worker's `/events/:login` (`fetchChannelEvents` in `services/embr/src/twitch.ts`), so a channel page asks
/// Twitch every few seconds instead of the worker.
public nonisolated enum ChannelEventsGQL {
    static let endpoint = URL(string: "https://gql.twitch.tv/gql")!
    static let pollHash = "e83188a3836c636393df3191665e543a03733d7c51d3ade3d85e42aa46c2bf55"
    static let predictionHash = "beb846598256b75bd7c1fe54a80431335996153e358ca9c7837ce7bb83d7d383"

    /// The batched request: the viewable poll first, then the newest active or locked prediction.
    public static func request(login: String) -> HTTPRequest {
        let operations: [[String: Any]] = [
            operation("ChannelPollContext_GetViewablePoll", variables: ["login": login], hash: pollHash),
            operation("ChannelPointsPredictionContext", variables: ["count": 1, "channelLogin": login], hash: predictionHash),
        ]
        let body = (try? JSONSerialization.data(withJSONObject: operations)) ?? Data()
        return HTTPRequest(
            method: .post,
            url: endpoint,
            headers: ["Client-ID": GQLPlayback.webClientID, "Content-Type": "application/json"],
            body: body
        )
    }

    /// The running poll and prediction in a batched response; either is nil when the channel has none or its part of the
    /// response cannot be read. Throws only when the response is not a batch at all.
    public static func decode(_ data: Data) throws -> ChannelEvents {
        guard let batch = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw APIError.decoding("Twitch GQL answered without a batch")
        }
        return ChannelEvents(
            poll: batch.first.flatMap(poll(from:)),
            prediction: batch.dropFirst().first.flatMap(prediction(from:))
        )
    }

    private static func operation(_ name: String, variables: [String: Any], hash: String) -> [String: Any] {
        [
            "operationName": name,
            "variables": variables,
            "extensions": ["persistedQuery": ["version": 1, "sha256Hash": hash]],
        ]
    }

    /// The statuses a poll is shown in: running, or just finished with its result (Twitch keeps a finished poll viewable
    /// for a short while; an archived one is gone from the channel).
    static let shownPollStatuses: Set<String> = ["ACTIVE", "COMPLETED", "TERMINATED"]

    private static func poll(from raw: Any) -> LivePoll? {
        guard let poll = object(raw, "data", "channel", "viewablePoll"),
              let id = poll["id"] as? String else { return nil }
        let status = string(poll["status"])
        guard shownPollStatuses.contains(status) else { return nil }
        let choices = (poll["choices"] as? [Any] ?? []).map { raw -> LivePoll.Choice in
            let choice = raw as? [String: Any] ?? [:]
            let total = present((choice["votes"] as? [String: Any])?["total"])
            return LivePoll.Choice(title: string(choice["title"]), votes: int(total ?? choice["totalVoters"]), voters: int(choice["totalVoters"]))
        }
        let started = epochSeconds(poll["startedAt"])
        let duration = Double(int(poll["durationSeconds"]))
        let ended = epochSeconds(poll["endedAt"])
        let settings = poll["settings"] as? [String: Any] ?? [:]
        let points = settings["communityPointsVotes"] as? [String: Any] ?? [:]
        return LivePoll(
            id: id,
            title: string(poll["title"], default: "Poll"),
            status: status,
            endsAt: ended != 0 ? ended : (started != 0 ? started + duration : 0),
            totalVotes: choices.reduce(0) { $0 + $1.votes },
            choices: choices,
            startedAt: started,
            voters: int(poll["totalVoters"]),
            channelPointsCost: bool(points["isEnabled"]) ? int(points["cost"]) : 0,
            multichoice: bool((settings["multichoice"] as? [String: Any])?["isEnabled"]),
            topContributor: contributor(poll["topCommunityPointsContributor"], amountKeys: ["communityPointsAmount"])
        )
    }

    private static func prediction(from raw: Any) -> LivePrediction? {
        guard let channel = object(raw, "data", "community", "channel") else { return nil }
        let active = channel["activePredictionEvents"] as? [Any] ?? []
        let locked = channel["lockedPredictionEvents"] as? [Any] ?? []
        guard let event = (active.first ?? locked.first) as? [String: Any],
              let id = event["id"] as? String else { return nil }
        let outcomes = (event["outcomes"] as? [Any] ?? []).map { raw -> LivePrediction.Outcome in
            let outcome = raw as? [String: Any] ?? [:]
            return LivePrediction.Outcome(
                title: string(outcome["title"]),
                color: string(outcome["color"], default: "BLUE"),
                points: int(outcome["totalPoints"]),
                users: int(outcome["totalUsers"]),
                id: string(outcome["id"]),
                topPredictors: (outcome["topPredictors"] as? [Any] ?? []).prefix(topPredictorLimit).compactMap {
                    contributor($0, amountKeys: ["points"])
                }
            )
        }
        let created = epochSeconds(event["createdAt"])
        let window = Double(int(event["predictionWindowSeconds"]))
        let lockedAt = epochSeconds(event["lockedAt"])
        return LivePrediction(
            id: id,
            title: string(event["title"], default: "Prediction"),
            status: string(event["status"]),
            locksAt: lockedAt != 0 ? lockedAt : (created != 0 ? created + window : 0),
            outcomes: outcomes,
            createdAt: created,
            createdBy: (event["createdBy"] as? [String: Any]).map { string($0["displayName"]) }.flatMap { $0.isEmpty ? nil : $0 },
            winningOutcomeID: (event["winningOutcome"] as? [String: Any]).map { string($0["id"]) }.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    /// How many of an outcome's biggest predictors are kept.
    static let topPredictorLimit = 5

    /// A contributor as Twitch writes one: the person under `user` and what they spent under the first of `amountKeys`
    /// it carries; nil without a name.
    private static func contributor(_ raw: Any?, amountKeys: [String]) -> EventContributor? {
        guard let entry = raw as? [String: Any] else { return nil }
        let user = entry["user"] as? [String: Any] ?? [:]
        let name = string(user["displayName"], default: string(user["login"]))
        guard !name.isEmpty else { return nil }
        let amount = amountKeys.lazy.compactMap { present(entry[$0]) }.first
        return EventContributor(name: name, amount: int(amount))
    }

    /// A JSON boolean; anything else is false.
    private static func bool(_ value: Any?) -> Bool {
        (value as? NSNumber)?.boolValue ?? false
    }

    private static func object(_ raw: Any, _ path: String...) -> [String: Any]? {
        var current = raw as? [String: Any]
        for key in path { current = current?[key] as? [String: Any] }
        return current
    }

    /// The value unless it is missing or JSON null, as JavaScript's `??` reads it.
    private static func present(_ value: Any?) -> Any? {
        value is NSNull ? nil : value
    }

    /// A JSON value as text the way the worker's `String(value ?? fallback)` reads it.
    private static func string(_ value: Any?, default fallback: String = "") -> String {
        switch value {
        case let text as String: text
        case let number as NSNumber: number.stringValue
        default: fallback
        }
    }

    /// A JSON number, or a numeric string, as a whole number; anything else is 0.
    private static func int(_ value: Any?) -> Int {
        switch value {
        case let number as NSNumber: number.intValue
        case let text as String: Int(Double(text) ?? 0)
        default: 0
        }
    }

    /// Whole seconds since 1970 for an ISO 8601 time, whatever its fraction (Twitch writes nanoseconds); 0 when absent.
    private static func epochSeconds(_ value: Any?) -> Double {
        guard let text = value as? String else { return 0 }
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: whole).map { $0.timeIntervalSince1970.rounded(.down) } ?? 0
    }
}
