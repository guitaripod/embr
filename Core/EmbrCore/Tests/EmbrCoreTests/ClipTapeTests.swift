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
    @Test func everyModeFetchesExactlyTheRangeItCanCompose() {
        let rules = ClipTapeRules()
        #expect(rules.fetchWindow(for: .fresh) == 7 * 24 * 60 * 60)
        #expect(rules.fetchWindow(for: .top) == 30 * 24 * 60 * 60)
        #expect(rules.fetchWindow(for: .catchUp) == 90 * 24 * 60 * 60)
    }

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

    @Test func twentyChannelsOfTwentyClipsFillSixtyPicksWithoutARepeatedChannel() {
        let clips = (0..<20).flatMap { channel in
            (0..<20).map { day in
                clip("channel\(channel)-day\(day)", channel: "channel\(channel)", game: "game\(day % 5)", days: Double(day))
            }
        }
        #expect(clips.count == 400)
        let tape = ClipTape.compose(mode: .fresh, pool: clips, seen: [], now: now, limit: 60)
        #expect(tape.count == 60)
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

    @Test func topWidensPastAWeekRatherThanShowingNothing() {
        let clips = [
            clip("twoWeeks", channel: "a", days: 20, views: 9_000)
        ]
        let tape = ClipTape.compose(mode: .top, pool: clips, seen: [], now: now)
        #expect(tape.map(\.id) == ["twoWeeks"])
    }

    @Test func topStopsWideningAtThirtyDays() {
        let clips = [
            clip("sixWeeks", channel: "a", days: 45, views: 9_000),
            clip("ancient", channel: "b", days: 400, views: 50_000)
        ]
        let tape = ClipTape.compose(mode: .top, pool: clips, seen: [], now: now)
        #expect(tape.isEmpty)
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

    @Test func catchUpIncludesAClipExactlyNinetyDaysOld() {
        let clips = [
            clip("ninetyOne", channel: "a", days: 91),
            clip("ninety", channel: "b", days: 90),
            clip("twenty", channel: "c", days: 20),
            clip("one", channel: "d", days: 1)
        ]
        let tape = ClipTape.compose(mode: .catchUp, pool: clips, seen: [], now: now)
        #expect(tape.map(\.id) == ["ninety", "twenty", "one"])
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

    @Test func replayPlaysTheWholePoolAgainInTheModesOwnOrder() {
        let clips = [
            clip("older", channel: "a", days: 6, views: 50),
            clip("newest", channel: "b", days: 1, views: 10),
            clip("loved", channel: "c", days: 3, views: 9_000)
        ]
        #expect(ClipTape.replay(mode: .fresh, pool: clips, now: now).map(\.id) == ["newest", "loved", "older"])
        #expect(ClipTape.replay(mode: .top, pool: clips, now: now).map(\.id) == ["loved", "older", "newest"])
        #expect(ClipTape.replay(mode: .catchUp, pool: clips, now: now).map(\.id) == ["older", "loved", "newest"])
    }

    @Test func replayOfAWhollySeenPoolFillsATapeWhileComposeReturnsNothing() {
        let clips = pool(12)
        let seen = Set(clips.map(\.id))
        for mode in ClipFeedMode.allCases {
            #expect(ClipTape.replay(mode: mode, pool: clips, now: now).count == clips.count, "\(mode) did not replay the pool")
            #expect(ClipTape.compose(mode: mode, pool: clips, seen: seen, now: now).isEmpty, "\(mode) repeated a seen clip")
        }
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
