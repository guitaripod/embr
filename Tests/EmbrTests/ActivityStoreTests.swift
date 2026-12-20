import EmbrCore
import Foundation
import GRDB
import Testing

@testable import Embr

@MainActor
struct ActivityStoreTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ id: String, _ kind: ActivityEntry.Kind, user: String, login: String? = nil, at minutes: Double, amount: Int = 1, tier: Int = 1, detail: String = "") -> ActivityEntry {
        ActivityEntry(id: id, channelID: "c", kind: kind, at: base.addingTimeInterval(minutes * 60), userID: user, userName: user.capitalized, userLogin: login ?? user, amount: amount, tier: tier, detail: detail)
    }

    private func makeDatabase() throws -> DatabaseManager {
        DatabaseManager(queue: try DatabaseQueue())
    }

    @Test func whatIsKeptComesBackWithItsThanksAndItsStreams() async throws {
        let database = try makeDatabase()
        let clock = base.addingTimeInterval(3_600)
        let store = ActivityStore(channelID: "c", database: database, now: { clock })
        await store.load()
        store.apply(.streamBegan(base))
        store.record(entry("a", .cheer, user: "fern", at: 5, amount: 500))
        store.record(entry("a", .cheer, user: "fern", at: 5, amount: 500))
        store.record(entry("b", .follow, user: "wren", at: 6))
        store.setThanked(["a"], true)
        store.apply(.streamEnded(base.addingTimeInterval(1_800)))
        try await Task.sleep(for: .milliseconds(200))

        let again = ActivityStore(channelID: "c", database: database, now: { clock })
        await again.load()
        #expect(again.entries.map(\.id) == ["a", "b"])
        #expect(again.entries.first?.thanked == true)
        #expect(again.streams == [ActivityStream(startedAt: base, endedAt: base.addingTimeInterval(1_800))])
        #expect(again.toThank == 0)
    }

    @Test func anotherChannelsEntriesAreNotKept() async throws {
        let store = ActivityStore(channelID: "c", database: try makeDatabase())
        store.record(ActivityEntry(id: "x", channelID: "other", kind: .cheer, at: base, userID: "u", userName: "U", amount: 100))
        #expect(store.entries.isEmpty)
    }

    @Test func aStreamLeftOpenByAnEarlierRunEndsAtItsLastActivity() async throws {
        let forgotten = ActivityStore(channelID: "c", database: nil)
        forgotten.apply(.entry(entry("a", .cheer, user: "fern", at: 50, amount: 100)))
        forgotten.apply(.streamBegan(base))
        forgotten.apply(.streamBegan(base.addingTimeInterval(86_400)))
        #expect(forgotten.streams.first?.endedAt == base.addingTimeInterval(3_000))
        #expect(forgotten.streams.last?.endedAt == nil)
    }

    @Test func aThankYouNamesWhatOnePersonGave() {
        let text = ActivityFormat.thanks(for: [
            entry("a", .resubscription, user: "fernwick", at: 0, amount: 14),
            entry("b", .cheer, user: "fernwick", at: 1, amount: 250),
        ])
        #expect(text.hasPrefix("Thank you @fernwick for 14 months"))
        #expect(text.contains("250 bits"))
    }

    @Test func aThankYouToManyNamesEveryoneAndStaysShortEnoughForChat() {
        let many = (0..<80).map { entry("e\($0)", .subscription, user: "viewer_number_\($0)", at: Double($0)) }
        let text = ActivityFormat.thanks(for: many)
        #expect(text.contains("@viewer_number_0"))
        #expect(text.contains("more"))
        #expect(text.count <= 500)
        let three = ActivityFormat.thanks(for: Array(many.prefix(3)))
        #expect(three.contains("@viewer_number_2"))
        #expect(!three.contains("more"))
    }

    @Test func aCheermoteIsNotWhatSomeoneSaid() {
        #expect(ActivityFormat.spoken("Cheer500 for the lighthouse fund") == "for the lighthouse fund")
        #expect(ActivityFormat.spoken("Cheer100") == "")
        #expect(ActivityFormat.spoken("route 66 forever") == "route 66 forever")
    }

    @Test func theSampleHasStreamsRegularsAndSomethingToThank() {
        let store = ActivityStore.sample(now: base)
        #expect(store.streams.count == 3)
        #expect(store.toThank > 0)
        let regulars = ActivityTimeline.regulars(entries: store.entries, streams: store.streams, since: base.addingTimeInterval(-30 * 86_400))
        #expect(regulars.first?.userID == "sample-copperlark")
        #expect(StudioSample.members["sample-copperlark"] != nil)
    }
}
