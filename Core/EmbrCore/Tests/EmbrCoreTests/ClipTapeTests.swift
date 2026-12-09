import Foundation
import Testing
@testable import EmbrCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func clip(
    _ id: String,
    channel: String,
    game: String = "509658",
    days: Double,
    views: Int = 100
) -> Clip {
    Clip(
        id: id,
        broadcasterID: channel,
        broadcasterName: channel,
        creatorName: "clipper",
        title: id,
        gameID: game,
        viewCount: views,
        createdAt: now.addingTimeInterval(-days * 86_400)
    )
}

private func pool(_ count: Int, channels: [String] = ["a", "b", "c", "d"], game: String = "509658") -> [Clip] {
    (0..<count).map { index in
        clip("c\(index)", channel: channels[index % channels.count], game: game, days: Double(index) * 0.5)
    }
}

struct ClipTapeTests {
    @Test func aSeenClipNeverComesBack() {
        let clips = pool(12)
        let seen: Set<String> = ["c0", "c3", "c7"]
        for mode in ClipFeedMode.allCases {
            let tape = ClipTape.compose(mode: mode, pool: clips, seen: seen, now: now)
            #expect(!tape.contains { seen.contains($0.id) }, "\(mode) replayed a seen clip")
            #expect(Set(tape.map(\.id)).count == tape.count, "\(mode) repeated a clip")
        }
    }

    @Test func noTwoPicksInARowComeFromOneChannel() {
        let tape = ClipTape.compose(mode: .fresh, pool: pool(24), seen: [], now: now)
        #expect(tape.count == 24)
        for (previous, next) in zip(tape, tape.dropFirst()) {
            #expect(previous.broadcasterID != next.broadcasterID)
        }
    }

    @Test func oneChannelCannotTakeMoreThanThreeOfTwenty() {
        let clips = (0..<12).map { clip("loud\($0)", channel: "loud", game: "g\($0)", days: Double($0)) }
            + (0..<4).map { clip("quiet\($0)", channel: "quiet", game: "q\($0)", days: Double($0) + 20) }
        let tape = ClipTape.compose(mode: .fresh, pool: clips, seen: [], now: now)
        for start in 0...(tape.count - 1) where tape.count >= 20 {
            let window = tape.dropFirst(start).prefix(20)
            #expect(window.filter { $0.broadcasterID == "loud" }.count <= 3)
        }
    }

    @Test func oneGameCannotTakeMoreThanTwoOfFiveWhenThePoolCanHelp() {
        let fortnite = (0..<10).map { clip("f\($0)", channel: "ch\($0)", game: "fortnite", days: Double($0)) }
        let others = (0..<30).map { clip("o\($0)", channel: "other\($0)", game: "minecraft", days: Double($0) * 0.5 + 0.25) }
        let tape = ClipTape.compose(mode: .fresh, pool: fortnite + others, seen: [], now: now)
        #expect(tape.count == 40)
        for start in 0...(tape.count - 5) {
            let window = tape.dropFirst(start).prefix(5)
            #expect(window.filter { $0.gameID == "fortnite" }.count <= 2)
        }
    }

    @Test func aPoolOfOneGameStillFillsTheTape() {
        let clips = (0..<10).map { clip("f\($0)", channel: "ch\($0)", game: "fortnite", days: Double($0)) }
        let tape = ClipTape.compose(mode: .fresh, pool: clips, seen: [], now: now)
        #expect(tape.count == 10)
    }

    @Test func rulesGiveWayOneAtATimeRatherThanReturningNothing() {
        let clips = (0..<6).map { clip("solo\($0)", channel: "solo", game: "same", days: Double($0)) }
        let tape = ClipTape.compose(mode: .fresh, pool: clips, seen: [], now: now)
        #expect(tape.count == 6)
        #expect(tape.map(\.id) == clips.map(\.id))
    }

    @Test func freshPutsTheNewestFirst() {
        let clips = [
            clip("old", channel: "a", days: 9),
            clip("new", channel: "b", days: 0.1),
            clip("mid", channel: "c", days: 3)
        ]
        let tape = ClipTape.compose(mode: .fresh, pool: clips, seen: [], now: now)
        #expect(tape.map(\.id) == ["new", "mid", "old"])
    }

    @Test func topSortsByViewsInsideAWeek() {
        let clips = [
            clip("lastMonth", channel: "a", days: 40, views: 9_000),
            clip("fewer", channel: "b", days: 2, views: 100),
            clip("most", channel: "c", days: 5, views: 900)
        ]
        let tape = ClipTape.compose(mode: .top, pool: clips, seen: [], now: now)
        #expect(tape.map(\.id) == ["most", "fewer"])
    }

    @Test func topWidensTheWindowRatherThanShowingNothing() {
        let clips = [
            clip("lastMonth", channel: "a", days: 40, views: 9_000),
            clip("twoMonths", channel: "b", days: 70, views: 100),
            clip("ancient", channel: "c", days: 400, views: 50_000)
        ]
        let tape = ClipTape.compose(mode: .top, pool: clips, seen: [], now: now)
        #expect(tape.map(\.id) == ["lastMonth", "twoMonths"])
    }

    @Test func catchUpIsOldestUnseenInsideNinetyDays() {
        let clips = [
            clip("ancient", channel: "a", days: 120),
            clip("january", channel: "b", days: 80),
            clip("february", channel: "c", days: 30)
        ]
        let tape = ClipTape.compose(mode: .catchUp, pool: clips, seen: [], now: now)
        #expect(tape.map(\.id) == ["january", "february"])
    }

    @Test func aQuietChannelGoesBeforeOneThatJustPlayed() {
        let clips = [
            clip("loud1", channel: "loud", days: 0),
            clip("quiet1", channel: "quiet", days: 4),
            clip("loud2", channel: "loud", game: "other", days: 1)
        ]
        let tape = ClipTape.compose(mode: .fresh, pool: clips, seen: [], recent: ["loud"], now: now)
        #expect(tape.first?.broadcasterID == "quiet")
    }

    @Test func theSamePoolAndHistoryMakeTheSameTape() {
        let clips = pool(30)
        let first = ClipTape.compose(mode: .fresh, pool: clips, seen: [], now: now)
        let second = ClipTape.compose(mode: .fresh, pool: clips.shuffled(), seen: [], now: now)
        #expect(Set(first.map(\.id)) == Set(second.map(\.id)))
    }

    @Test func aLimitShorterThanThePoolIsHonoured() {
        let tape = ClipTape.compose(mode: .fresh, pool: pool(50), seen: [], now: now, limit: 8)
        #expect(tape.count == 8)
        #expect(ClipTape.compose(mode: .fresh, pool: pool(50), seen: [], now: now, limit: 0).isEmpty)
    }

    @Test func theUnseenCountMatchesWhatTheModeWouldPlay() {
        let clips = [
            clip("seen", channel: "a", days: 1),
            clip("fresh", channel: "b", days: 2),
            clip("stale", channel: "c", days: 200)
        ]
        #expect(ClipTape.unseenCount(mode: .fresh, pool: clips, seen: ["seen"], now: now) == 2)
        #expect(ClipTape.unseenCount(mode: .top, pool: clips, seen: ["seen"], now: now) == 1)
        #expect(ClipTape.unseenCount(mode: .catchUp, pool: clips, seen: ["seen"], now: now) == 1)
    }
}
