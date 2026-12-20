import Foundation
import Testing
@testable import EmbrCore

@Suite struct ActivityRadarTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let fox = ActivityChannel(id: "1", login: "lumenfox", name: "LumenFox")

    func video(_ id: String, type: String, hoursAgo: Double) -> VideoOnDemand {
        VideoOnDemand(id: id, userID: "1", userLogin: "lumenfox", userName: "LumenFox", title: "v\(id)", createdAt: now.addingTimeInterval(-hoursAgo * 3_600), publishedAt: now.addingTimeInterval(-hoursAgo * 3_600), thumbnailURLTemplate: "https://x/%{width}x%{height}.jpg", viewCount: 10, durationSeconds: 600, type: type)
    }

    func clip(_ id: String, views: Int, hoursAgo: Double) -> Clip {
        Clip(id: id, broadcasterID: "1", broadcasterName: "LumenFox", creatorName: "fan", title: "c\(id)", gameID: "", viewCount: views, createdAt: now.addingTimeInterval(-hoursAgo * 3_600), thumbnailURL: URL(string: "https://x/\(id).jpg"), duration: 30, url: URL(string: "https://clips.twitch.tv/\(id)"))
    }

    func stream(_ user: String, id: String, viewers: Int) -> LiveStream {
        LiveStream(id: id, userID: user, userLogin: user, userName: user, gameID: "g", gameName: "Game", title: "t", viewerCount: viewers, startedAt: now, language: "en", thumbnailURLTemplate: "")
    }

    func emote(_ id: String, _ provider: EmoteProvider = .sevenTV) -> Emote {
        Emote(id: id, name: "e\(id)", provider: provider, images: EmoteImageSet(urlsByScale: [.x2: URL(string: "https://e/\(id)")!]))
    }

    @Test func onlyNewHighlightsAndUploadsAreNews() {
        let videos = [video("a", type: "archive", hoursAgo: 1), video("b", type: "highlight", hoursAgo: 1), video("c", type: "upload", hoursAgo: 30), video("d", type: "upload", hoursAgo: 2)]
        let alerts = ActivityRadar.newVideos(videos, channel: fox, since: now.addingTimeInterval(-24 * 3_600))
        #expect(alerts.map(\.id) == ["video-b", "video-d"])
        #expect(alerts.first?.extra.imageURLs == ["https://x/320x180.jpg"])
        #expect(alerts.first?.extra.url == "https://www.twitch.tv/videos/b")
    }

    @Test func aClipFarAheadOfTheChannelsUsualIsTakingOff() {
        let clips = [clip("hot", views: 4_000, hoursAgo: 3), clip("a", views: 300, hoursAgo: 30), clip("b", views: 500, hoursAgo: 40), clip("c", views: 400, hoursAgo: 50)]
        let alert = ActivityRadar.risingClip(clips, channel: fox, now: now)
        #expect(alert?.id == "clip-hot")
        #expect(alert?.extra.count == 4_000)
    }

    @Test func aClipAtTheChannelsUsualIsNot() {
        let clips = [clip("x", views: 900, hoursAgo: 3), clip("a", views: 800, hoursAgo: 30), clip("b", views: 700, hoursAgo: 40), clip("c", views: 600, hoursAgo: 50)]
        #expect(ActivityRadar.risingClip(clips, channel: fox, now: now) == nil)
    }

    @Test func anOldClipIsNotTakingOff() {
        #expect(ActivityRadar.risingClip([clip("old", views: 90_000, hoursAgo: 30)], channel: fox, now: now) == nil)
    }

    @Test func addedEmotesAreFoundOnlyAfterAFirstLook() {
        let first = ActivityRadar.addedEmotes(previous: nil, current: [emote("1")], channel: fox, now: now)
        #expect(first.alert == nil)
        let second = ActivityRadar.addedEmotes(previous: first.known, current: [emote("1"), emote("2"), emote("3", .betterTTV)], channel: fox, now: now)
        #expect(second.alert?.extra.count == 2)
        #expect(second.alert?.extra.imageURLs == ["https://e/2", "https://e/3"])
        let same = ActivityRadar.addedEmotes(previous: second.known, current: [emote("1"), emote("2"), emote("3", .betterTTV)], channel: fox, now: now)
        #expect(same.alert == nil)
    }

    @Test func aWholeNewEmoteSetIsNotNews() {
        let many = (0..<80).map { emote("n\($0)") }
        #expect(ActivityRadar.addedEmotes(previous: ["sevenTV:old"], current: many, channel: fox, now: now).alert == nil)
    }

    @Test func aRecordNeedsAWeekOfWatchingAndAFifthMore() {
        var book = ActivityRadar.records(book: .init(), streams: [stream("a", id: "s1", viewers: 100)], now: now).book
        let early = ActivityRadar.records(book: book, streams: [stream("a", id: "s1", viewers: 200)], now: now.addingTimeInterval(86_400))
        #expect(early.alerts.isEmpty)
        book = early.book
        let small = ActivityRadar.records(book: book, streams: [stream("a", id: "s2", viewers: 210)], now: now.addingTimeInterval(8 * 86_400))
        #expect(small.alerts.isEmpty)
        let big = ActivityRadar.records(book: small.book, streams: [stream("a", id: "s3", viewers: 300)], now: now.addingTimeInterval(9 * 86_400))
        #expect(big.alerts.map(\.id) == ["record-s3"])
        #expect(big.alerts.first?.extra.count == 210)
        let again = ActivityRadar.records(book: big.book, streams: [stream("a", id: "s3", viewers: 400)], now: now.addingTimeInterval(9 * 86_400 + 60))
        #expect(again.alerts.isEmpty)
    }

    @Test func upcomingTakesEachChannelsNextStreamAndSkipsTheLive() {
        let soon = ScheduleSegment(id: "s1", startTime: now.addingTimeInterval(3_600), endTime: nil, title: "Soon", categoryName: "Game", isRecurring: true, canceledUntil: nil)
        let later = ScheduleSegment(id: "s2", startTime: now.addingTimeInterval(7_200), endTime: nil, title: "Later", categoryName: nil, isRecurring: true, canceledUntil: nil)
        let far = ScheduleSegment(id: "s3", startTime: now.addingTimeInterval(4 * 86_400), endTime: nil, title: "Far", categoryName: nil, isRecurring: false, canceledUntil: nil)
        let off = ScheduleSegment(id: "s4", startTime: now.addingTimeInterval(5_000), endTime: nil, title: "Off", categoryName: nil, isRecurring: true, canceledUntil: now.addingTimeInterval(9_000))
        let other = ActivityChannel(id: "2", login: "b", name: "B")
        let live = ActivityChannel(id: "3", login: "c", name: "C")
        let result = ActivityRadar.upcoming([(fox, [later, soon, far]), (other, [off]), (live, [soon])], live: ["3"], now: now)
        #expect(result.map(\.id) == ["s1", "s4"])
        #expect(result.last?.isCanceled == true)
    }

    @Test func theGameTallyKeepsAMonthAndLeavesOutNonGames() {
        var tally = ActivityRadar.GameTally()
        tally.note([LiveStream(id: "1", userID: "a", userLogin: "a", userName: "a", gameID: "g1", gameName: "Elden Ring", title: "", viewerCount: 1, startedAt: now, language: "en", thumbnailURLTemplate: ""),
                    LiveStream(id: "2", userID: "b", userLogin: "b", userName: "b", gameID: "g1", gameName: "Elden Ring", title: "", viewerCount: 1, startedAt: now, language: "en", thumbnailURLTemplate: ""),
                    LiveStream(id: "3", userID: "c", userLogin: "c", userName: "c", gameID: "jc", gameName: "Just Chatting", title: "", viewerCount: 1, startedAt: now, language: "en", thumbnailURLTemplate: "")], now: now)
        #expect(tally.games(limit: 10).map(\.id) == ["g1"])
        #expect(tally.games(limit: 10).first?.channels == 2)
        tally.note([], now: now.addingTimeInterval(31 * 86_400))
        #expect(tally.games(limit: 10).isEmpty)
    }

    @Test func releasesAreCreditedWithTheChannelsThatPlayTheGameOrWhatItExpands() throws {
        let json = """
        [{"id": 10, "name": "Base Game", "first_release_date": 1800000000, "cover": {"image_id": "abc"}},
         {"id": 11, "name": "Base Game: Expansion", "first_release_date": 1800086400, "parent_game": {"id": 10, "name": "Base Game"}},
         {"id": 12, "name": "Unrelated", "first_release_date": 1800000000}]
        """
        let releases = try ActivityRadar.releases(from: Data(json.utf8), channelsByIGDB: [10: 3])
        #expect(releases.map(\.id) == [10, 11])
        #expect(releases.first?.coverURL == "https://images.igdb.com/igdb/image/upload/t_cover_big/abc.jpg")
        #expect(releases.last?.parentName == "Base Game")
        #expect(releases.last?.channels == 3)
        #expect(ActivityRadar.releaseQuery(igdbIDs: [10, 20], from: now, to: now.addingTimeInterval(60)).contains("id = (10,20)"))
    }

    @Test func twitchStatusTellsWhatIsTroubled() throws {
        let json = """
        {"components": [{"name": "Login", "status": "operational"}, {"name": "Video (Watching)", "status": "partial_outage"}],
         "incidents": [{"name": "Video issues", "status": "investigating", "shortlink": "https://stspg.io/x"}]}
        """
        let status = try ActivityRadar.TwitchStatus.decode(Data(json.utf8))
        #expect(status.isTroubled)
        #expect(status.troubled.map(\.name) == ["Video (Watching)"])
        let calm = try ActivityRadar.TwitchStatus.decode(Data(#"{"components": [{"name": "Chat", "status": "operational"}], "incidents": []}"#.utf8))
        #expect(!calm.isTroubled)
    }

    @Test func whispersGatherIntoThreadsWithUnreadCounts() throws {
        let json = #"{"from_user_id": "9", "from_user_login": "kite", "from_user_name": "Kite", "to_user_id": "1", "to_user_login": "me", "to_user_name": "Me", "whisper_id": "w1", "whisper": {"text": "hey"}}"#
        let first = try Whisper.received(Data(json.utf8), at: now)
        #expect(first.partner.login == "kite")
        let reply = Whisper(id: "w2", partner: first.partner, text: "hi", at: now.addingTimeInterval(10), isOutgoing: true)
        let second = Whisper(id: "w3", partner: first.partner, text: "?", at: now.addingTimeInterval(20), isOutgoing: false)
        let threads = WhisperThread.threads([second, first, reply], readThrough: ["9": now.addingTimeInterval(5)])
        #expect(threads.count == 1)
        #expect(threads.first?.messages.map(\.id) == ["w1", "w2", "w3"])
        #expect(threads.first?.unread == 1)
    }

    @Test func oldAlertsDecodeWithoutExtras() throws {
        let alert = LiveAlert(id: "a", kind: .live, channelID: "1", login: "l", name: "n", streamID: "s", title: "", gameName: "", startedAt: now, at: now, viewerCount: 1, thumbnailURLTemplate: "")
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(alert)) as! [String: Any]
        json["extra"] = nil
        let decoded = try JSONDecoder().decode(LiveAlert.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded == alert)
    }

    @Test func newKindsNeverReachTheLockScreen() {
        let quiet = ActivityRadar.newVideos([video("b", type: "highlight", hoursAgo: 0)], channel: fox, since: .distantPast)
        #expect(LiveAlertPlan.notes(for: quiet, mode: .everyone, favorites: ["1"], choices: [:], now: now).isEmpty)
    }
}
