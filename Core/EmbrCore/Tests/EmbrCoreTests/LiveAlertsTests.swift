import Foundation
import Testing
@testable import EmbrCore

@Suite struct LiveAlertsTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func stream(_ user: String, id: String? = nil, game: String = "1", startedAt: Date, viewers: Int = 100) -> LiveStream {
        LiveStream(
            id: id ?? "s-\(user)",
            userID: user,
            userLogin: user,
            userName: user.capitalized,
            gameID: game,
            gameName: "Game \(game)",
            title: "\(user)'s stream",
            viewerCount: viewers,
            startedAt: startedAt,
            language: "en",
            thumbnailURLTemplate: "https://x/{width}x{height}.jpg"
        )
    }

    @Test func theFirstLookOnlyRemembers() {
        let step = LiveAlertDiff.step(ledger: LiveAlertLedger(), live: [stream("a", startedAt: start)], favorites: [], now: start)
        #expect(step.alerts.isEmpty)
        #expect(step.ledger.live["a"]?.streamID == "s-a")
        #expect(step.ledger.takenAt == start)
    }

    @Test func aChannelThatComesOnlineIsAnAlert() {
        let first = LiveAlertDiff.step(ledger: LiveAlertLedger(), live: [], favorites: [], now: start)
        let later = start.addingTimeInterval(600)
        let step = LiveAlertDiff.step(ledger: first.ledger, live: [stream("a", startedAt: start.addingTimeInterval(300))], favorites: [], now: later)
        #expect(step.alerts.map(\.id) == ["live-s-a"])
        #expect(step.alerts.first?.kind == .live)
        #expect(step.alerts.first?.at == start.addingTimeInterval(300))
    }

    @Test func aStreamThatWasRunningBeforeTheLastLookIsNotNews() {
        let first = LiveAlertDiff.step(ledger: LiveAlertLedger(), live: [], favorites: [], now: start)
        let step = LiveAlertDiff.step(ledger: first.ledger, live: [stream("a", startedAt: start.addingTimeInterval(-3_600))], favorites: [], now: start.addingTimeInterval(60))
        #expect(step.alerts.isEmpty)
    }

    @Test func aRestartedStreamIsANewAlert() {
        let first = LiveAlertDiff.step(ledger: LiveAlertLedger(), live: [stream("a", id: "one", startedAt: start)], favorites: [], now: start)
        let step = LiveAlertDiff.step(ledger: first.ledger, live: [stream("a", id: "two", startedAt: start.addingTimeInterval(900))], favorites: [], now: start.addingTimeInterval(1_000))
        #expect(step.alerts.map(\.id) == ["live-two"])
    }

    @Test func onlyFavoritesTellOfACategoryChange() {
        let live = [stream("a", game: "1", startedAt: start), stream("b", game: "1", startedAt: start)]
        let first = LiveAlertDiff.step(ledger: LiveAlertLedger(), live: live, favorites: ["a"], now: start)
        let moved = [stream("a", game: "2", startedAt: start), stream("b", game: "2", startedAt: start)]
        let step = LiveAlertDiff.step(ledger: first.ledger, live: moved, favorites: ["a"], now: start.addingTimeInterval(600))
        #expect(step.alerts.count == 1)
        #expect(step.alerts.first?.kind == .category)
        #expect(step.alerts.first?.channelID == "a")
        #expect(step.alerts.first?.previousGameName == "Game 1")
        #expect(step.alerts.first?.gameName == "Game 2")
    }

    @Test func thePlanFollowsTheModeAndEachChannelsChoice() {
        let now = start.addingTimeInterval(60)
        let alerts = [LiveAlert.live(stream("a", startedAt: start)), LiveAlert.live(stream("b", startedAt: start))]
        #expect(LiveAlertPlan.notes(for: alerts, mode: .off, favorites: ["a"], choices: ["a": true, "b": true], now: now).isEmpty)
        #expect(LiveAlertPlan.notes(for: alerts, mode: .picked, favorites: ["a"], choices: [:], now: now).isEmpty)
        #expect(LiveAlertPlan.notes(for: alerts, mode: .picked, favorites: [], choices: ["b": true], now: now) == [.single(alerts[1])])
        #expect(LiveAlertPlan.notes(for: alerts, mode: .favorites, favorites: ["a"], choices: [:], now: now) == [.single(alerts[0])])
        #expect(LiveAlertPlan.notes(for: alerts, mode: .favorites, favorites: ["a"], choices: ["a": false, "b": true], now: now) == [.single(alerts[1])])
        #expect(LiveAlertPlan.notes(for: alerts, mode: .everyone, favorites: [], choices: ["a": false], now: now) == [.single(alerts[1])])
    }

    @Test func everyChannelIsQuietUntilPicked() {
        #expect(LiveAlertMode.allCases.first == .picked)
        #expect(!LiveAlertPlan.hears("a", mode: .picked, favorites: ["a"], choices: [:]))
        #expect(LiveAlertPlan.hears("a", mode: .picked, favorites: [], choices: ["a": true]))
        #expect(!LiveAlertPlan.hears("a", mode: .everyone, favorites: [], choices: ["a": false]))
    }

    @Test func aStreamLongStartedGoesToTheInboxOnly() {
        let alert = LiveAlert.live(stream("a", startedAt: start))
        let now = start.addingTimeInterval(LiveAlertPlan.lateness + 60)
        #expect(LiveAlertPlan.notes(for: [alert], mode: .everyone, favorites: [], choices: [:], now: now).isEmpty)
    }

    @Test func aCrowdFoldsIntoOneNotificationWithFavoritesStillOnTheirOwn() {
        let alerts = (0..<6).map { LiveAlert.live(stream("c\($0)", startedAt: start, viewers: $0)) }
        let notes = LiveAlertPlan.notes(for: alerts, mode: .everyone, favorites: ["c1"], choices: [:], now: start)
        #expect(notes.count == 2)
        #expect(notes.first == .single(alerts[1]))
        guard case .digest(let rest)? = notes.last else { Issue.record("no digest"); return }
        #expect(rest.map(\.channelID) == ["c5", "c4", "c3", "c2", "c0"])
    }

    @Test func threeOrFewerArriveOneByOne() {
        let alerts = (0..<3).map { LiveAlert.live(stream("c\($0)", startedAt: start)) }
        let notes = LiveAlertPlan.notes(for: alerts, mode: .everyone, favorites: [], choices: [:], now: start)
        #expect(notes.count == 3)
    }

    @Test func theInboxKeepsTwoWeeksOnceEachNewestFirst() {
        let old = LiveAlert.live(stream("old", startedAt: start))
        let fresh = LiveAlert.live(stream("new", startedAt: start.addingTimeInterval(LiveAlertInbox.keep)))
        let merged = LiveAlertInbox.merge([old, fresh], [fresh], now: start.addingTimeInterval(LiveAlertInbox.keep + 10))
        #expect(merged.map(\.id) == ["live-s-new"])
    }
}
