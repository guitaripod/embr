import Foundation
import Testing
@testable import EmbrCore

struct ActivityTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func entry(_ id: String, _ kind: ActivityEntry.Kind, user: String?, at minutes: Double, amount: Int = 1, tier: Int = 0, thanked: Bool = false) -> ActivityEntry {
        ActivityEntry(id: id, channelID: "c", kind: kind, at: base.addingTimeInterval(minutes * 60), userID: user, userName: user.map { "Name\($0)" } ?? "", amount: amount, tier: tier, thanked: thanked)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    @Test func onePersonsMomentsCloseTogetherAreOneStory() {
        let moments = ActivityTimeline.moments([
            entry("f", .follow, user: "a", at: 0),
            entry("s", .subscription, user: "a", at: 5, tier: 1),
            entry("c", .cheer, user: "a", at: 12, amount: 500),
            entry("x", .cheer, user: "b", at: 6, amount: 100),
        ])
        #expect(moments.count == 2)
        let story = moments.first { $0.userID == "a" }
        #expect(story?.chronological.map(\.id) == ["f", "s", "c"])
        #expect(story?.lead?.kind == .cheer)
    }

    @Test func aStoryEndsAfterQuarterOfAnHourOfQuiet() {
        let moments = ActivityTimeline.moments([
            entry("c1", .cheer, user: "a", at: 0, amount: 100),
            entry("c2", .cheer, user: "a", at: 16, amount: 100),
        ])
        #expect(moments.count == 2)
    }

    @Test func loneFollowsArrivingTogetherBecomeOneWave() {
        let moments = ActivityTimeline.moments([
            entry("f1", .follow, user: "a", at: 0),
            entry("f2", .follow, user: "b", at: 0.5),
            entry("f3", .follow, user: "c", at: 1),
            entry("f4", .follow, user: "d", at: 1.5),
            entry("s", .subscription, user: "e", at: 30, tier: 1),
            entry("f5", .follow, user: "f", at: 40),
        ])
        #expect(moments.map(\.shape) == [.person, .person, .followWave])
        #expect(moments.last?.entries.count == 4)
    }

    @Test func twoLoneFollowsAreNoWave() {
        let moments = ActivityTimeline.moments([
            entry("f1", .follow, user: "a", at: 0),
            entry("f2", .follow, user: "b", at: 0.5),
        ])
        #expect(moments.allSatisfy { $0.shape == .person })
    }

    @Test func anonymousGiftsAreNeverMergedTogether() {
        let moments = ActivityTimeline.moments([
            entry("g1", .giftBomb, user: nil, at: 0, amount: 5),
            entry("g2", .giftBomb, user: nil, at: 1, amount: 10),
        ])
        #expect(moments.count == 2)
    }

    @Test func eventsFallIntoTheirStreamWithSlackAndOtherwiseTheirDay() {
        let streams = [
            ActivityStream(startedAt: base, endedAt: base.addingTimeInterval(3_600)),
            ActivityStream(startedAt: base.addingTimeInterval(86_400)),
        ]
        let sections = ActivityTimeline.build(
            entries: [
                entry("early", .follow, user: "a", at: -5),
                entry("during", .cheer, user: "b", at: 30, amount: 100),
                entry("raidout", .raid, user: "c", at: 68, amount: 40),
                entry("between", .follow, user: "d", at: 600),
                entry("tonight", .subscription, user: "e", at: 1_445, tier: 1),
            ],
            streams: streams,
            now: base.addingTimeInterval(86_400 + 3_600),
            calendar: utc
        )
        #expect(sections.count == 3)
        guard case .live = sections[0].kind else {
            Issue.record("live stream should come first, got \(sections[0].kind)")
            return
        }
        #expect(sections[0].totals.subs == 1)
        guard case .offStream = sections[1].kind else {
            Issue.record("the day between should come second")
            return
        }
        guard case .stream = sections[2].kind else {
            Issue.record("the ended stream should come last")
            return
        }
        #expect(sections[2].moments.flatMap(\.entries).map(\.id).sorted() == ["during", "early", "raidout"])
        #expect(sections[2].totals.raiders == 40)
    }

    @Test func aLiveStreamWithNothingYetStillHasItsSection() {
        let sections = ActivityTimeline.build(entries: [], streams: [ActivityStream(startedAt: base)], now: base.addingTimeInterval(60))
        #expect(sections.count == 1)
        #expect(sections.first?.moments.isEmpty == true)
    }

    @Test func toThankKeepsOnlyUnthankedSupport() {
        let entries = [
            entry("f", .follow, user: "a", at: 0),
            entry("c", .cheer, user: "b", at: 1, amount: 100),
            entry("t", .cheer, user: "c", at: 2, amount: 100, thanked: true),
            entry("r", .redemption, user: "d", at: 3, amount: 300),
            entry("g", .giftBomb, user: "e", at: 4, amount: 5, tier: 1),
        ]
        let sections = ActivityTimeline.build(entries: entries, streams: [], filter: .toThank, now: base.addingTimeInterval(600), calendar: utc)
        #expect(sections.flatMap(\.moments).flatMap(\.entries).map(\.id).sorted() == ["c", "g"])
        #expect(ActivityTotals(entries).toThank == 2)
    }

    @Test func searchMatchesNamesAndMessages() {
        var cheer = entry("c", .cheer, user: "b", at: 1, amount: 100)
        cheer = ActivityEntry(id: cheer.id, channelID: "c", kind: .cheer, at: cheer.at, userID: "b", userName: "Fernwick", amount: 100, message: "love the harbour")
        let entries = [entry("f", .follow, user: "a", at: 0), cheer]
        #expect(ActivityTimeline.build(entries: entries, streams: [], query: "HARBOUR", now: base, calendar: utc).flatMap(\.moments).count == 1)
        #expect(ActivityTimeline.build(entries: entries, streams: [], query: "fern", now: base, calendar: utc).flatMap(\.moments).count == 1)
        #expect(ActivityTimeline.build(entries: entries, streams: [], query: "nobody", now: base, calendar: utc).isEmpty)
    }

    @Test func aPersonIsToldFromEverythingKept() {
        let streams = [ActivityStream(startedAt: base, endedAt: base.addingTimeInterval(3_600)), ActivityStream(startedAt: base.addingTimeInterval(86_400), endedAt: base.addingTimeInterval(90_000))]
        let entries = [
            entry("f", .follow, user: "a", at: -600),
            entry("s", .subscription, user: "a", at: 10, tier: 2),
            entry("r", .resubscription, user: "a", at: 1_450, amount: 7, tier: 2),
            entry("c", .cheer, user: "a", at: 20, amount: 300),
            entry("g", .giftBomb, user: "a", at: 1_460, amount: 5, tier: 1),
            entry("x", .raid, user: "a", at: 1_470, amount: 80),
            entry("o", .cheer, user: "b", at: 25, amount: 999),
        ]
        let person = ActivityPerson(userID: "a", entries: entries, streams: streams)
        #expect(person?.entries.count == 6)
        #expect(person?.followedAt == base.addingTimeInterval(-36_000))
        #expect(person?.subscribedMonths == 7)
        #expect(person?.tier == 2)
        #expect(person?.bits == 300)
        #expect(person?.gifted == 5)
        #expect(person?.raids == 1)
        #expect(person?.biggestRaid == 80)
        #expect(person?.streams == 2)
    }

    @Test func regularsAreRankedByWhatTheyGaveRecently() {
        let entries = [
            entry("a1", .cheer, user: "a", at: 0, amount: 300),
            entry("b1", .giftBomb, user: "b", at: 1, amount: 5, tier: 1),
            entry("c1", .follow, user: "c", at: 2),
            entry("d1", .cheer, user: "d", at: -100_000, amount: 50_000),
        ]
        let regulars = ActivityTimeline.regulars(entries: entries, streams: [], since: base.addingTimeInterval(-3_600))
        #expect(regulars.map(\.userID) == ["b", "a"])
    }

    @Test func alertsBecomeEntriesAndOtherEventsDoNot() {
        let at = base
        let cheer = ActivityEntry(event: .cheer(StudioCheer(id: "k1", userID: "7", userName: "Fern", bits: 250, message: "hi")), channelID: "c", at: at)
        #expect(cheer?.kind == .cheer)
        #expect(cheer?.amount == 250)
        #expect(cheer?.id == "cheer-k1")
        let gift = ActivityEntry(event: .subscription(StudioSubscription(id: "s1", userID: "8", userName: "Lark", kind: .gift(recipientName: "Pip"), tier: .one, isPrime: false, message: "")), channelID: "c", at: at)
        #expect(gift?.kind == .giftedSub)
        #expect(gift?.detail == "Pip")
        let anonymous = ActivityEntry(event: .giftBomb(StudioGiftBomb(id: "b1", gifterID: "", gifterName: nil, count: 10, tier: .one)), channelID: "c", at: at)
        #expect(anonymous?.userID == nil)
        let followed = Date(timeIntervalSince1970: 1_799_000_000)
        let live = ActivityEntry(event: .follow(StudioFollow(userID: "9", userName: "Wren", followedAt: followed)), channelID: "c", at: at)
        #expect(live?.at == followed)
        #expect(ActivityEntry(event: .streamOffline, channelID: "c", at: at) == nil)
    }

    @Test func aFollowSeenLiveAndAgainFromHelixIsOneEntry() {
        let followed = Date(timeIntervalSince1970: 1_799_000_000.4)
        let live = ActivityEntry(event: .follow(StudioFollow(userID: "9", userName: "Wren", followedAt: followed)), channelID: "c", at: base)
        let backfilled = ActivityEntry(event: .follow(StudioFollow(userID: "9", userName: "Wren", userLogin: "wren", followedAt: followed)), channelID: "c", at: base.addingTimeInterval(500))
        #expect(live?.id == backfilled?.id)
    }
}
