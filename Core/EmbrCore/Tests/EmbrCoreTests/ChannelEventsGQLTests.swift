import Foundation
import Testing
@testable import EmbrCore

@Suite("ChannelEventsGQL")
struct ChannelEventsGQLTests {
    private func decode(_ json: String) throws -> ChannelEvents {
        try ChannelEventsGQL.decode(Data(json.utf8))
    }

    @Test("One batched POST to Twitch's GQL asks for the poll and then the prediction")
    func request() throws {
        let request = ChannelEventsGQL.request(login: "somechannel")
        #expect(request.method == .post)
        #expect(request.url.absoluteString == "https://gql.twitch.tv/gql")
        #expect(request.headers["Client-ID"] == GQLPlayback.webClientID)
        let batch = try #require(try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [[String: Any]])
        #expect(batch.map { $0["operationName"] as? String } == ["ChannelPollContext_GetViewablePoll", "ChannelPointsPredictionContext"])
        #expect((batch[0]["variables"] as? [String: Any])?["login"] as? String == "somechannel")
        #expect((batch[1]["variables"] as? [String: Any])?["channelLogin"] as? String == "somechannel")
    }

    @Test("An active poll and a locked prediction read as the worker reads them")
    func activePollLockedPrediction() throws {
        let events = try decode("""
        [{"data":{"channel":{"id":"1","viewablePoll":{"id":"p1","title":"Next game?","status":"ACTIVE",
          "startedAt":"2026-12-11T18:00:00.114122109Z","durationSeconds":120,"endedAt":null,
          "choices":[{"title":"A","votes":{"total":7}},{"title":"B","votes":{"total":null},"totalVoters":3}]}}}},
         {"data":{"community":{"id":"1","channel":{"activePredictionEvents":[],"lockedPredictionEvents":[
          {"id":"e1","title":"Win?","status":"LOCKED","createdAt":"2026-12-11T18:00:00Z","predictionWindowSeconds":60,
           "lockedAt":null,"outcomes":[{"title":"Yes","color":"BLUE","totalPoints":500,"totalUsers":4},{"title":"No","totalPoints":"250"}]}]}}}}]
        """)
        let start = 1_797_012_000.0
        #expect(events.poll == LivePoll(id: "p1", title: "Next game?", status: "ACTIVE", endsAt: start + 120, totalVotes: 10,
                                        choices: [.init(title: "A", votes: 7), .init(title: "B", votes: 3)]))
        #expect(events.prediction == LivePrediction(id: "e1", title: "Win?", status: "LOCKED", locksAt: start + 60,
                                                    outcomes: [.init(title: "Yes", color: "BLUE", points: 500, users: 4),
                                                               .init(title: "No", color: "BLUE", points: 250, users: 0)]))
    }

    @Test("A finished poll, no prediction and an errored half read as nothing running")
    func nothingRunning() throws {
        let events = try decode("""
        [{"data":{"channel":{"viewablePoll":{"id":"p1","status":"COMPLETED","choices":[]}}}},
         {"errors":[{"message":"PersistedQueryNotFound"}]}]
        """)
        #expect(events == .empty)
    }

    @Test("A response that is not a batch throws, so the poller can ask the worker instead")
    func notABatch() {
        #expect(throws: (any Error).self) { try decode(#"{"errors":[{"message":"bad"}]}"#) }
    }
}
