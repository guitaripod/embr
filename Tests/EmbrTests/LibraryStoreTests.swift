import EmbrCore
import Foundation
import GRDB
import Testing

@testable import Embr

/// The Library keeps what was saved across launches, writes a playing video's position on a cadence rather than every
/// tick, and lets a save and a removal in quick succession land in the order they were made.
@MainActor
struct LibraryStoreTests {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    private func clip(_ id: String) -> Clip {
        Clip(id: id, broadcasterID: "1", broadcasterName: "Ember", creatorName: "maker", title: id, viewCount: 10,
             createdAt: base, duration: 30)
    }

    private func video(_ id: String, duration: Int = 7_200) -> VideoOnDemand {
        VideoOnDemand(id: id, userID: "1", userLogin: "ember", userName: "Ember", title: id, createdAt: base,
                      publishedAt: base, thumbnailURLTemplate: "", viewCount: 0, durationSeconds: duration, type: "archive")
    }

    private func makeDatabase() throws -> DatabaseManager {
        DatabaseManager(queue: try DatabaseQueue())
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }

    @Test func savedClipsAndVideosComeBackNewestFirst() async throws {
        let database = try makeDatabase()
        let store = LibraryStore(database: database)
        await store.load()
        store.save(clip("a"), at: base)
        store.save(clip("b"), at: base.addingTimeInterval(60))
        store.save(video("v"), at: base)
        #expect(store.isSaved(clipID: "a"))
        #expect(store.isSaved(videoID: "v"))
        try await settle()

        let again = LibraryStore(database: database)
        await again.load()
        #expect(again.clips.map(\.id) == ["b", "a"])
        #expect(again.videos.map(\.id) == ["v"])
        #expect(again.clips.first?.clip.broadcasterName == "Ember")
    }

    @Test func aSaveTakenBackAtOnceStaysTakenBack() async throws {
        let database = try makeDatabase()
        let store = LibraryStore(database: database)
        await store.load()
        for _ in 0..<5 {
            #expect(store.toggle(clip("a")))
            #expect(!store.toggle(clip("a")))
        }
        #expect(store.toggle(video("v")))
        #expect(!store.toggle(video("v")))
        try await settle()

        let again = LibraryStore(database: database)
        await again.load()
        #expect(again.clips.isEmpty)
        #expect(again.videos.isEmpty)
    }

    @Test func positionsReachTheDatabaseEveryFifteenSecondsAndOnClose() async throws {
        let database = try makeDatabase()
        let store = LibraryStore(database: database)
        await store.load()
        let vod = video("v")
        store.recordProgress(vod, position: 100, at: base)
        store.recordProgress(vod, position: 105, at: base.addingTimeInterval(5))
        try await settle()
        #expect(await database.videoProgress().first?.position == 100)

        store.recordProgress(vod, position: 116, at: base.addingTimeInterval(16))
        try await settle()
        #expect(await database.videoProgress().first?.position == 116)

        store.recordProgress(vod, position: 120, at: base.addingTimeInterval(20), flush: true)
        try await settle()
        #expect(await database.videoProgress().first?.position == 120)
        #expect(store.resumePosition(for: vod) == 115)
    }

    @Test func continueWatchingLeavesOutWhatIsBarelyStartedOrFinished() async throws {
        let store = LibraryStore(database: try makeDatabase())
        await store.load()
        let now = Date()
        store.recordProgress(video("started"), position: 10, at: now)
        store.recordProgress(video("middle"), position: 1_800, at: now)
        store.recordProgress(video("done"), position: 7_190, at: now)
        #expect(store.continueWatching.map(\.id) == ["middle"])
        #expect(store.resumePosition(for: video("started")) == nil)
        #expect(store.resumePosition(for: video("done")) == nil)

        store.clearProgress(videoID: "middle")
        #expect(store.continueWatching.isEmpty)
        #expect(store.resumePosition(for: video("middle")) == nil)
    }

    @Test func anotherDevicesNewerPositionWinsAndAnOlderOneDoesNot() async throws {
        let store = LibraryStore(database: try makeDatabase())
        await store.load()
        let vod = video("v")
        store.recordProgress(vod, position: 600, at: base, flush: true)
        store.adopt(progress: [VideoProgress(video: vod, position: 300, updatedAt: base.addingTimeInterval(-60))])
        #expect(store.progress["v"]?.position == 600)
        store.adopt(progress: [VideoProgress(video: vod, position: 900, updatedAt: base.addingTimeInterval(60))])
        #expect(store.progress["v"]?.position == 900)
    }

    @Test func eraseLeavesNothingBehind() async throws {
        let store = LibraryStore(database: try makeDatabase())
        await store.load()
        store.save(clip("a"))
        store.recordProgress(video("v"), position: 600, at: base)
        store.reset()
        #expect(store.clips.isEmpty)
        #expect(store.progress.isEmpty)
        #expect(!store.isSaved(clipID: "a"))
    }
}
