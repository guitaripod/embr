import Foundation
import Testing
import GRDB
import EmbrCore
@testable import Embr

@MainActor
@Suite struct ActivityRadarCenterTests {
    private func makeDatabase() throws -> DatabaseManager {
        DatabaseManager(queue: try DatabaseQueue())
    }

    private func stream(_ user: String, viewers: Int, id: String = UUID().uuidString, game: String = "g1") -> LiveStream {
        LiveStream(
            id: id, userID: user, userLogin: user, userName: user, gameID: game, gameName: "Game \(game)",
            title: "t", viewerCount: viewers, startedAt: Date(), language: "en", thumbnailURLTemplate: "", tags: [], isMature: false
        )
    }

    /// GRDB keeps dates to the millisecond, so the tests use whole seconds.
    private var now: Date { Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down)) }

    @Test func aTimelineItemKeepsWhatItIsAbout() async throws {
        let database = try makeDatabase()
        let now = now
        let clip = LiveAlert(
            id: "clip-1", kind: .clip, channelID: "c", login: "c", name: "C", streamID: "", title: "wow", gameName: "maker",
            startedAt: now, at: now, viewerCount: 900, thumbnailURLTemplate: "",
            extra: LiveAlert.Extra(itemID: "1", imageURLs: ["https://a/b.jpg"], count: 900, url: "https://clips")
        )
        let plain = LiveAlert(
            id: "live-1", kind: .live, channelID: "c", login: "c", name: "C", streamID: "s", title: "", gameName: "",
            startedAt: now, at: now.addingTimeInterval(-60), viewerCount: 1, thumbnailURLTemplate: ""
        )
        await database.addLiveAlerts([clip, plain], now: now)
        let stored = await database.liveAlerts().map(\.alert)
        #expect(stored.first { $0.id == "clip-1" } == clip)
        #expect(stored.first { $0.id == "live-1" }?.extra == LiveAlert.Extra.none)
    }

    @Test func whispersComeBackInOrderAndOnlyOnce() async throws {
        let database = try makeDatabase()
        let partner = ActivityChannel(id: "p", login: "p", name: "P")
        let now = now
        let first = Whisper(id: "1", partner: partner, text: "hi", at: now.addingTimeInterval(-10), isOutgoing: false)
        let second = Whisper(id: "2", partner: partner, text: "yo", at: now, isOutgoing: true)
        await database.addWhisper(second)
        await database.addWhisper(first)
        await database.addWhisper(first)
        #expect(await database.whispers() == [first, second])
    }

    @Test func theRadarRemembersAudiencesAndGamesAcrossLaunches() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("radar-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let database = try makeDatabase()
        let radar = ActivityRadarCenter(database: database, file: file)
        let start = Date()
        #expect(radar.observe([stream("a", viewers: 100)], now: start).isEmpty)
        let record = radar.observe([stream("a", viewers: 200, id: "s2")], now: start.addingTimeInterval(8 * 86_400))
        #expect(record.map(\.id) == ["record-s2"])
        #expect(record.first?.extra.count == 100)

        let again = ActivityRadarCenter(database: database, file: file)
        #expect(again.state.book.peaks["a"]?.viewers == 200)
        #expect(again.state.tally.games(limit: 5).map(\.id) == ["g1"])
    }
}
