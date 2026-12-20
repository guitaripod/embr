#if DEBUG
import Foundation

/// The demo's polls and predictions, shaped like the worker's `/events` reply and alive: votes and points come in
/// over time with the lead changing hands, the clock runs out, and the result stays up for a minute before the event
/// is gone. The clock starts when the channel page first asks. `SHOT_POLLSECONDS` and `SHOT_PREDICTIONSECONDS` set how
/// long each runs, `SHOT_EVENTSAFTER` when it begins; `SHOT_PREDICTION=locked|resolved|cancelled|many` poses the
/// prediction.
enum DemoEvents {
    nonisolated(unsafe) private static var started: [String: Double] = [:]

    static func events(login: String, now: Double) -> [String: Any] {
        switch login {
        case "lumenfox":
            return ["poll": poll(now: now, start: start(login, now: now)) ?? NSNull(), "prediction": NSNull()]
        case "northerncrane":
            return ["poll": NSNull(), "prediction": prediction(now: now, start: start(login, now: now)) ?? NSNull()]
        default:
            return ["poll": NSNull(), "prediction": NSNull()]
        }
    }

    /// When the event began: six seconds before the page first asked, or `SHOT_EVENTSAFTER` seconds after it, so a
    /// measurement can see the card arrive on a page that has settled.
    private static func start(_ login: String, now: Double) -> Double {
        if let start = started[login] { return start }
        let start = now + (option("EventsAfter").flatMap(Double.init) ?? -6)
        started[login] = start
        return start
    }

    private static func seconds(_ name: String, default fallback: Double) -> Double {
        option(name).flatMap(Double.init) ?? fallback
    }

    /// `ScreenshotRouter.option`, read off the main actor: the demo transport answers from any task.
    private static func option(_ name: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-screenshot" + name), index + 1 < args.count { return args[index + 1] }
        return ProcessInfo.processInfo.environment["SHOT_" + name.uppercased()]
    }

    /// Votes that climb at different speeds, so the second choice overtakes the first a little before halfway.
    private static func poll(now: Double, start: Double) -> [String: Any]? {
        let length = seconds("PollSeconds", default: 140)
        let ends = start + length
        guard now < ends + 60 else { return nil }
        guard now >= start else { return nil }
        let elapsed = min(now, ends) - start
        let rates: [(String, Double, Int)] = [("Glass cannon", 9.5, 640), ("Tank build", 15.5, 120), ("Chaos mode", 5.2, 210), ("Pacifist run", 1.4, 40)]
        let choices: [[String: Any]] = rates.map { title, rate, base in
            let votes = base + Int(rate * elapsed)
            return ["title": title, "votes": votes, "voters": Int(Double(votes) * 0.82)]
        }
        let total = choices.reduce(0) { $0 + ($1["votes"] as? Int ?? 0) }
        return [
            "id": "poll-1", "title": "Which loadout for the next run?", "status": now < ends ? "ACTIVE" : "COMPLETED",
            "endsAt": ends, "startedAt": start, "totalVotes": total, "voters": Int(Double(total) * 0.8),
            "channelPointsCost": 100, "multichoice": false,
            "topContributor": ["name": "PixelPilot", "amount": 2400],
            "choices": choices,
        ]
    }

    private static func prediction(now: Double, start: Double) -> [String: Any]? {
        let pose = option("Prediction")
        let window = seconds("PredictionSeconds", default: 210)
        let locks = start + window
        guard now >= start else { return nil }
        let elapsed = max(0, min(now, locks) - start)
        let outcomes: [[String: Any]]
        if pose == "many" {
            let titles = ["Bronze", "Silver", "Gold", "Platinum", "Diamond", "Master"]
            outcomes = titles.enumerated().map { index, title in
                let points = (6 - index) * 21_000 + Int(elapsed) * (index + 1) * 180
                return ["id": "o\(index)", "title": title, "color": "BLUE", "points": points, "users": points / 900,
                        "topPredictors": [["name": "Viewer\(index)", "amount": points / 9]]]
            }
        } else {
            let yes = 182_000 + Int(elapsed * 1_450)
            let no = 251_000 + Int(elapsed * 620)
            outcomes = [
                ["id": "yes", "title": "Yes, clean win", "color": "BLUE", "points": yes, "users": yes / 410,
                 "topPredictors": [["name": "CraneFan", "amount": 50_000], ["name": "Tidewalker", "amount": 32_500], ["name": "mossbyte", "amount": 20_000]]],
                ["id": "no", "title": "No, it slips away", "color": "PINK", "points": no, "users": no / 520,
                 "topPredictors": [["name": "Skeptic", "amount": 75_000], ["name": "lowroller", "amount": 18_000]]],
            ]
        }
        let status: String
        var winner: Any = NSNull()
        switch pose {
        case "locked": status = "LOCKED"
        case "resolved":
            status = "RESOLVED"
            winner = "yes"
        case "cancelled": status = "CANCELED"
        default:
            guard now < locks + 90 else { return nil }
            status = now < locks ? "ACTIVE" : (now < locks + 30 ? "LOCKED" : "RESOLVED")
            if status == "RESOLVED" { winner = "yes" }
        }
        return [
            "id": "prediction-1", "title": "Does the next game end in a win?", "status": status,
            "locksAt": locks, "createdAt": start, "createdBy": "NorthernCrane", "winningOutcomeID": winner,
            "outcomes": outcomes,
        ]
    }
}
#endif
