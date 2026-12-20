import Foundation
import Testing
@testable import EmbrCore

@Suite("Library")
struct LibraryTests {
    private static let start = Date(timeIntervalSince1970: 1_780_000_000)

    private static func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    private static func clip(
        _ id: String, channel: String = "1", name: String = "Ember", title: String = "", views: Int = 10,
        created: Double = 0, duration: Double = 30, creator: String = "maker"
    ) -> Clip {
        Clip(
            id: id, broadcasterID: channel, broadcasterName: name, creatorName: creator, title: title.isEmpty ? id : title,
            viewCount: views, createdAt: at(created), duration: duration)
    }

    private static func video(
        _ id: String, user: String = "1", published: Double = 0, duration: Int = 7_200, type: String = "archive", title: String = ""
    ) -> VideoOnDemand {
        VideoOnDemand(
            id: id, userID: user, userLogin: "u\(user)", userName: "User \(user)", title: title.isEmpty ? id : title,
            createdAt: at(published), publishedAt: at(published), thumbnailURLTemplate: "", viewCount: 0,
            durationSeconds: duration, type: type)
    }

    @Test func theLaterOfASaveAndARemovalWinsWhicheverDeviceMergesFirst() {
        var phone = SavedLedger()
        var pad = SavedLedger()
        phone.save("a", at: Self.at(1))
        phone.save("b", at: Self.at(2))
        pad.save("b", at: Self.at(1))
        pad.remove("b", at: Self.at(3))
        pad.save("c", at: Self.at(4))
        phone.remove("c", at: Self.at(5))
        let one = phone.merged(with: pad)
        let other = pad.merged(with: phone)
        #expect(one == other)
        #expect(one.ids == ["a"])
        #expect(one.removals.keys.sorted() == ["b", "c"])
    }

    @Test func aTieGoesToTheRemovalAndAnOlderSaveCannotReviveIt() {
        var ledger = SavedLedger()
        ledger.save("a", at: Self.at(1))
        ledger.remove("a", at: Self.at(1))
        #expect(!ledger.contains("a"))
        ledger.save("a", at: Self.at(0.5))
        #expect(!ledger.contains("a"))
        ledger.save("a", at: Self.at(2))
        #expect(ledger.contains("a"))
        #expect(ledger.removals["a"] == nil)
        #expect(SavedLedger(saved: ["x": Self.at(1)], removals: ["x": Self.at(1)]).ids.isEmpty)
    }

    @Test func mergingIsIdempotentCommutativeAndAssociativeOnRandomHistories() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<300 {
            let ledgers = (0..<3).map { _ in
                var ledger = SavedLedger()
                for _ in 0..<12 {
                    let id = "c\(Int.random(in: 0..<6, using: &random))"
                    let when = Self.at(Double(Int.random(in: 0..<20, using: &random)))
                    if Bool.random(using: &random) { ledger.save(id, at: when) } else { ledger.remove(id, at: when) }
                }
                return ledger
            }
            let (a, b, c) = (ledgers[0], ledgers[1], ledgers[2])
            #expect(a.merged(with: a) == a)
            #expect(a.merged(with: b) == b.merged(with: a))
            #expect(a.merged(with: b).merged(with: c) == a.merged(with: b.merged(with: c)))
            for id in a.merged(with: b).saved.keys { #expect(a.merged(with: b).removals[id] == nil) }
        }
    }

    @Test func recordingAListChangeSavesWhatAppearedAndRemovesWhatWent() {
        var ledger = SavedLedger()
        ledger.record(from: [], to: ["a": Self.at(1), "b": Self.at(2)], at: Self.at(2))
        #expect(ledger.ids == ["b", "a"])
        ledger.record(from: ["a", "b"], to: ["b": Self.at(2)], at: Self.at(3))
        #expect(ledger.ids == ["b"])
        #expect(ledger.removals["a"] == Self.at(3))
    }

    @Test func oldRemovalsAreForgottenAndTheLedgerStaysCompact() throws {
        var ledger = SavedLedger()
        ledger.remove("old", at: Self.start)
        ledger.remove("new", at: Self.start.addingTimeInterval(SavedLedger.removalMemory - 10))
        let pruned = ledger.pruned(now: Self.start.addingTimeInterval(SavedLedger.removalMemory + 1))
        #expect(pruned.removals.keys.sorted() == ["new"])
        var big = SavedLedger()
        for index in 0..<4_000 { big.save("ExpensiveTenderPenguinPogChamp-\(index)AbCdEfGhIjK", at: Self.at(Double(index))) }
        let data = try JSONEncoder().encode(big)
        #expect(data.count < SavedLedger.cloudBudget)
        #expect(try JSONDecoder().decode(SavedLedger.self, from: data) == big)
    }

    @Test func aVideoResumesJustBeforeWhereItWasLeft() {
        #expect(VideoResume.startPosition(saved: nil, duration: 7_200) == nil)
        #expect(VideoResume.startPosition(saved: 12, duration: 7_200) == nil)
        #expect(VideoResume.startPosition(saved: 1_800, duration: 7_200) == 1_795)
        #expect(VideoResume.startPosition(saved: 7_100, duration: 7_200) == nil)
        #expect(VideoResume.isFinished(position: 7_100, duration: 7_200))
        #expect(!VideoResume.isFinished(position: 6_900, duration: 7_200))
        #expect(VideoResume.isFinished(position: 14_200, duration: 14_400))
        #expect(VideoResume.isFinished(position: 165, duration: 180))
        #expect(VideoResume.isInProgress(position: 60, duration: 180))
        #expect(VideoResume.startPosition(saved: 600, duration: 0) == 595)
        #expect(VideoResume.fraction(position: 1_800, duration: 7_200) == 0.25)
        #expect(VideoResume.fraction(position: 9_000, duration: 7_200) == 1)
        #expect(VideoResume.remaining(position: 1_800, duration: 7_200) == 5_400)
    }

    @Test func savedClipsFilterSortAndSearch() {
        let saved = [
            SavedClip(clip: Self.clip("a", title: "Clutch ace", views: 50, created: 10, duration: 20), savedAt: Self.at(1)),
            SavedClip(clip: Self.clip("b", channel: "2", name: "Cinder", title: "The cat joins", views: 900, created: 5, duration: 60), savedAt: Self.at(3)),
            SavedClip(clip: Self.clip("c", title: "Chat called it", views: 300, created: 30, duration: 45, creator: "acefan"), savedAt: Self.at(2)),
        ]
        #expect(LibraryShelf.clips(saved, order: .recentlySaved).map(\.id) == ["b", "c", "a"])
        #expect(LibraryShelf.clips(saved, order: .mostViewed).map(\.id) == ["b", "c", "a"])
        #expect(LibraryShelf.clips(saved, order: .newest).map(\.id) == ["c", "a", "b"])
        #expect(LibraryShelf.clips(saved, order: .longest).map(\.id) == ["b", "c", "a"])
        #expect(LibraryShelf.clips(saved, order: .recentlySaved, channelID: "1").map(\.id) == ["c", "a"])
        #expect(LibraryShelf.clips(saved, order: .recentlySaved, query: "ace").map(\.id) == ["c", "a"])
        #expect(LibraryShelf.clips(saved, order: .recentlySaved, query: "cinder").map(\.id) == ["b"])
        #expect(LibraryShelf.clips(saved, order: .recentlySaved, query: "  ").count == 3)
        #expect(LibraryShelf.clips(saved, order: .recentlySaved, query: "zzz").isEmpty)
        let channels = LibraryShelf.channels(saved)
        #expect(channels.map(\.id) == ["1", "2"])
        #expect(channels.map(\.count) == [2, 1])
        #expect(channels.first?.name == "Ember")
    }

    @Test func continueWatchingKeepsWhatWasLeftPartWayThrough() {
        let now = Self.at(0)
        let progress = [
            VideoProgress(video: Self.video("started"), position: 1_200, updatedAt: Self.at(-10)),
            VideoProgress(video: Self.video("latest"), position: 400, updatedAt: Self.at(-1)),
            VideoProgress(video: Self.video("peek"), position: 10, updatedAt: Self.at(-2)),
            VideoProgress(video: Self.video("done"), position: 7_190, updatedAt: Self.at(-3)),
            VideoProgress(video: Self.video("stale"), position: 900, updatedAt: now.addingTimeInterval(-LibraryShelf.continueMemory - 1)),
        ]
        #expect(LibraryShelf.continueWatching(progress, now: now).map(\.id) == ["latest", "started"])
        #expect(progress[0].fraction == 1_200.0 / 7_200.0)
        #expect(progress[3].isFinished)
    }

    @Test func freshFromFavoritesIsTheNewestUnstartedBroadcastPerFavorite() {
        let now = Self.at(0)
        let day = 24.0 * 60
        let videos = [
            Self.video("a-new", user: "a", published: -1 * day),
            Self.video("a-old", user: "a", published: -3 * day),
            Self.video("b-upload", user: "b", published: -0.5 * day, type: "upload"),
            Self.video("b-high", user: "b", published: -2 * day, type: "highlight"),
            Self.video("c-started", user: "c", published: -0.2 * day),
            Self.video("d-stale", user: "d", published: -8 * day),
            Self.video("x-stranger", user: "x", published: -0.1 * day),
        ]
        let fresh = LibraryShelf.fresh(videos, favorites: ["a", "b", "c", "d"], started: ["c-started"], now: now)
        #expect(fresh.map(\.id) == ["a-new", "b-high"])
    }

    @Test func savedVideosSearchByTitleAndChannel() {
        let saved = [
            SavedVideo(video: Self.video("v1", user: "1", title: "Speedrun night"), savedAt: Self.at(1)),
            SavedVideo(video: Self.video("v2", user: "2", title: "Cozy farming"), savedAt: Self.at(2)),
        ]
        #expect(LibraryShelf.videos(saved).map(\.id) == ["v2", "v1"])
        #expect(LibraryShelf.videos(saved, query: "speed").map(\.id) == ["v1"])
        #expect(LibraryShelf.videos(saved, query: "user 2").map(\.id) == ["v2"])
    }

    @Test func lookupsAskForAHundredIDsAtMost() {
        let factory = HelixRequestFactory(clientID: "abc")
        let ids = (0..<130).map { "id\($0)" }
        let clips = factory.clipsByIDs(ids, token: "t")
        let items = URLComponents(url: clips.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(clips.url.path.hasSuffix("/helix/clips"))
        #expect(items.count == 100)
        #expect(items.allSatisfy { $0.name == "id" })
        #expect(factory.videosByIDs(["v1", "v2"], token: "t").url.query == "id=v1&id=v2")
    }

    @Test func progressTakesTheLaterWriteAndAClearWinsATie() {
        var phone = ProgressLedger()
        var pad = ProgressLedger()
        phone.record("v", position: 600, at: Self.at(1))
        pad.record("v", position: 1_200, at: Self.at(2))
        pad.record("w", position: 300, at: Self.at(1))
        phone.record("w", position: nil, at: Self.at(1))
        phone.record("v", position: 10, at: Self.at(0))
        let merged = phone.merged(with: pad)
        #expect(merged == pad.merged(with: phone))
        #expect(merged.entries["v"]?.position == 1_200)
        #expect(merged.entries["w"]?.position == nil)
        #expect(merged.entries["w"] != nil)
    }

    @Test func progressForgetsTheOldAndKeepsTheNewestWithinCapacity() {
        var ledger = ProgressLedger()
        for index in 0..<(ProgressLedger.capacity + 40) {
            ledger.record("v\(index)", position: 100, at: Self.at(Double(index)))
        }
        ledger.record("ancient", position: 100, at: Self.start.addingTimeInterval(-LibraryShelf.continueMemory - 60))
        let pruned = ledger.pruned(now: Self.at(1_000))
        #expect(pruned.entries.count == ProgressLedger.capacity)
        #expect(pruned.entries["ancient"] == nil)
        #expect(pruned.entries["v0"] == nil)
        #expect(pruned.entries["v\(ProgressLedger.capacity + 39)"] != nil)
    }
}
