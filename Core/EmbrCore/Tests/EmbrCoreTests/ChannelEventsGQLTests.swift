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
                                        choices: [.init(title: "A", votes: 7), .init(title: "B", votes: 3, voters: 3)], startedAt: start))
        #expect(events.prediction == LivePrediction(id: "e1", title: "Win?", status: "LOCKED", locksAt: start + 60,
                                                    outcomes: [.init(title: "Yes", color: "BLUE", points: 500, users: 4),
                                                               .init(title: "No", color: "BLUE", points: 250, users: 0)], createdAt: start))
    }

    @Test("An archived poll, no prediction and an errored half read as nothing running")
    func nothingRunning() throws {
        let events = try decode("""
        [{"data":{"channel":{"viewablePoll":{"id":"p1","status":"ARCHIVED","choices":[]}}}},
         {"errors":[{"message":"PersistedQueryNotFound"}]}]
        """)
        #expect(events == .empty)
    }

    @Test("A finished poll keeps its result, voters, channel points vote and multiple choice, as Twitch wrote one on 2026-12-20")
    func finishedPoll() throws {
        let events = try decode("""
        [{"data":{"channel":{"id":"1382689860","viewablePoll":{"id":"d348","choices":[
          {"id":"c1","title":"Dolphin","tokens":{"communityPoints":0},"totalVoters":0,"votes":{"total":0,"communityPoints":0,"base":0}},
          {"id":"c2","title":"Sleeping Pajamas","totalVoters":2,"votes":{"total":2,"communityPoints":0,"base":2}},
          {"id":"c3","title":"CatWoman","totalVoters":5,"votes":{"total":5,"communityPoints":0,"base":5}}],
          "durationSeconds":120,"startedAt":"2026-12-20T11:14:03.077696584Z","endedAt":"2026-12-20T11:16:03.077696584Z",
          "status":"COMPLETED","title":"What should she wear?","totalVoters":7,"votes":{"total":7,"communityPoints":0,"base":7},
          "settings":{"communityPointsVotes":{"cost":250,"isEnabled":true},"multichoice":{"isEnabled":true}},
          "remainingDurationMilliseconds":0,
          "topCommunityPointsContributor":{"user":{"displayName":"Mira"},"communityPointsAmount":1500}}}}},
         {"data":{"community":{"channel":{"activePredictionEvents":[],"lockedPredictionEvents":[]}}}}]
        """)
        let poll = try #require(events.poll)
        #expect(poll.status == "COMPLETED")
        #expect(poll.choices == [.init(title: "Dolphin", votes: 0, voters: 0), .init(title: "Sleeping Pajamas", votes: 2, voters: 2), .init(title: "CatWoman", votes: 5, voters: 5)])
        #expect(poll.voters == 7)
        #expect(poll.totalVotes == 7)
        #expect(poll.startedAt == 1_797_765_243)
        #expect(poll.endsAt == 1_797_765_363)
        #expect(poll.channelPointsCost == 250)
        #expect(poll.multichoice)
        #expect(poll.topContributor == EventContributor(name: "Mira", amount: 1500))
        #expect(events.prediction == nil)
    }

    @Test("A prediction keeps its outcome ids, top predictors, creator and winner")
    func richPrediction() throws {
        let events = try decode("""
        [{"data":{"channel":{"viewablePoll":null}}},
         {"data":{"community":{"channel":{"activePredictionEvents":[{"id":"e1","title":"Map 2","status":"RESOLVED",
           "createdAt":"2026-12-20T10:28:50.932426062Z","createdBy":{"displayName":"kisadda"},"lockedAt":"2026-12-20T10:45:07.1Z",
           "predictionWindowSeconds":1800,"winningOutcome":{"id":"o2"},
           "outcomes":[{"id":"o1","title":"BC","color":"BLUE","totalPoints":2576022,"totalUsers":417,
             "topPredictors":[{"points":250000,"user":{"displayName":"chkaaaaa59rus"}},{"points":150129,"user":{"displayName":"ansar"}},
               {"points":3,"user":{"displayName":"a"}},{"points":2,"user":{"displayName":"b"}},{"points":1,"user":{"displayName":"c"}},{"points":0,"user":{"displayName":"d"}}]},
             {"id":"o2","title":"Tyloo","color":"PINK","totalPoints":1190516,"totalUsers":158,"topPredictors":[{"points":90000,"user":null}]}]}],
           "lockedPredictionEvents":[]}}}}]
        """)
        let prediction = try #require(events.prediction)
        #expect(prediction.createdBy == "kisadda")
        #expect(prediction.winningOutcomeID == "o2")
        #expect(prediction.createdAt == 1_797_762_530)
        #expect(prediction.locksAt == 1_797_763_507)
        #expect(prediction.outcomes.map(\.id) == ["o1", "o2"])
        #expect(prediction.outcomes[0].topPredictors.count == ChannelEventsGQL.topPredictorLimit)
        #expect(prediction.outcomes[0].topPredictors.first == EventContributor(name: "chkaaaaa59rus", amount: 250000))
        #expect(prediction.outcomes[1].topPredictors.isEmpty)
    }

    @Test("The worker's older JSON, without the richer fields, still decodes")
    func workerJSONWithoutRicherFields() throws {
        let json = """
        {"poll":{"id":"p","title":"T","status":"ACTIVE","endsAt":10,"totalVotes":3,"choices":[{"title":"A","votes":3}]},
         "prediction":{"id":"e","title":"P","status":"LOCKED","locksAt":5,"outcomes":[{"title":"Y","color":"BLUE","points":9,"users":2}]}}
        """
        let events = try WorkerEndpoints.decodeChannelEvents(Data(json.utf8))
        #expect(events.poll == LivePoll(id: "p", title: "T", status: "ACTIVE", endsAt: 10, totalVotes: 3, choices: [.init(title: "A", votes: 3)]))
        #expect(events.prediction?.outcomes.first == .init(title: "Y", color: "BLUE", points: 9, users: 2))
    }

    @Test("Every richer field survives the worker's JSON both ways")
    func roundTrip() throws {
        let events = ChannelEvents(
            poll: LivePoll(id: "p", title: "T", status: "COMPLETED", endsAt: 10, totalVotes: 3, choices: [.init(title: "A", votes: 3, voters: 2)],
                           startedAt: 4, voters: 2, channelPointsCost: 100, multichoice: true, topContributor: .init(name: "N", amount: 7)),
            prediction: LivePrediction(id: "e", title: "P", status: "RESOLVED", locksAt: 5,
                                       outcomes: [.init(title: "Y", color: "BLUE", points: 9, users: 2, id: "o", topPredictors: [.init(name: "Q", amount: 9)])],
                                       createdAt: 1, createdBy: "C", winningOutcomeID: "o")
        )
        let data = try JSONEncoder().encode(events)
        #expect(try WorkerEndpoints.decodeChannelEvents(data) == events)
    }

    @Test("A response that is not a batch throws, so the poller can ask the worker instead")
    func notABatch() {
        #expect(throws: (any Error).self) { try decode(#"{"errors":[{"message":"bad"}]}"#) }
    }
}
