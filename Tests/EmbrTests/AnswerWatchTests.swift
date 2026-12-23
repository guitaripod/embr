import Combine
import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

/// Messages the streamer reads aloud, on a stream nobody has to listen to: live, where the viewer hears of their own
/// ahead of time, and in a chat that is played back with its picture.
@MainActor
struct AnswerWatchTests {
    private struct Page {
        let video: VideoViewController
        let listening: ListeningController
        let chat: ChatViewModel
        let store: SettingsStore
        let looks: SubtitleLookStore
    }

    /// A page hears its player's first word on where it is one turn after it was made, so the place is set after that.
    private func page(_ source: VideoSource, language: String = "en-US") async throws -> Page {
        let name = "AnswerWatchTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let store = SettingsStore(defaults: defaults)
        let video = VideoViewController(source: source, player: DemoVideoPlayer(), store: store, active: false)
        video.loadViewIfNeeded()
        let listening = ListeningController(page: video, store: store)
        listening.isPosed = true
        listening.setTwitchLanguage(String(language.prefix(2)))
        listening.need(.subtitles, true)
        listening.listener.pose([], in: .init(spoken: Locale(identifier: language), read: nil))
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: false, mode: .sample)
        let looks = SubtitleLookStore(
            defaults: defaults, days: .local("subtitles", suite: name), isMember: { false }, memberChanges: Empty<Void, Never>().eraseToAnyPublisher()
        )
        try await Task.sleep(for: .milliseconds(50))
        return Page(video: video, listening: listening, chat: ChatViewModel(room: room, currentUserLogin: "me"), store: store, looks: looks)
    }

    private func message(_ id: String, by login: String = "viewer", at time: Double, _ text: String) -> ChatMessage {
        ChatMessage(
            id: id, channelID: "c", timestamp: Date(timeIntervalSince1970: time), author: ChatUser(id: login, login: login, displayName: login),
            fragments: [.text(text)]
        )
    }

    private func arrive(_ messages: [ChatMessage], in page: Page) async {
        _ = await page.chat.store.append(messages)
        page.chat.arrivalsSubject.send(messages)
        try? await Task.sleep(for: .milliseconds(150))
    }

    private func marks(in page: Page) async -> [String] {
        await page.chat.store.snapshot().rows.filter { $0.message.readAloud != nil }.map(\.id)
    }

    /// Waits for the marks to be `expected`, for up to four seconds.
    private func waitForMarks(_ expected: [String], in page: Page) async -> [String] {
        for _ in 0 ..< 80 where await marks(in: page) != expected { try? await Task.sleep(for: .milliseconds(50)) }
        return await marks(in: page)
    }

    @Test func theViewerHearsOfTheirOwnBeforeItIsRead() async throws {
        let page = try await page(.live(login: "lumenfox"))
        let picture = try #require(page.video.pictureTime)
        let watch = AnswerWatch(chat: page.chat, listening: page.listening, viewer: "Me", streamer: "lumenfox", store: page.store, looks: page.looks)
        var told: [AnswerWatch.Own] = []
        watch.onOwn = { told.append($0) }
        await arrive([
            message("own", by: "me", at: picture, "which shield would you take for a first run?"),
            message("other", at: picture, "does the parry window change on hard mode"),
            message("bot", by: "nightbot", at: picture, "which shield would you take for a first run"),
        ], in: page)
        page.listening.listener.clauses.send(SpokenClause(text: "Which shield would you take for a first run?", from: picture + 1.6, to: picture + 4))
        try await Task.sleep(for: .milliseconds(300))
        #expect(await marks(in: page).isEmpty)
        #expect(told == [.coming(ReadAloud(from: picture + 1.6, to: told.first?.moment.to ?? 0))])
        #expect(await waitForMarks(["own"], in: page) == ["own"])
        #expect(told.count == 2)
        watch.stop()
    }

    /// Wherever the line ends, "Read aloud" goes to the next one whole, in scripts with spaces and in those without.
    @Test(arguments: ["Read aloud", "読み上げ済み", "已朗讀", "อ่านออกเสียงแล้ว", "소리 내어 읽음"])
    func theMarkIsNeverCutInTwo(mark: String) {
        let font = UIFont.systemFont(ofSize: 15), whole = MessageLayout.unbroken(mark) as NSString
        let storage = NSTextStorage(string: "hello there  " + (whole as String), attributes: [.font: font])
        let manager = NSLayoutManager(), container = NSTextContainer(size: .zero)
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let range = NSRange(location: storage.length - whole.length, length: whole.length)
        let narrow = whole.size(withAttributes: [.font: font]).width.rounded(.up) + 12
        for width in stride(from: narrow, through: narrow + 100, by: 5) {
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            manager.ensureLayout(for: container)
            var lines = 0
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { _, _, _, _, _ in lines += 1 }
            #expect(lines == 1, "\(mark) at \(width)")
        }
    }

    @Test func nothingIsMarkedWithTheSwitchOff() async throws {
        let page = try await page(.live(login: "lumenfox"))
        page.store.update { settings in
            var preferences = settings.subtitlePreferences
            preferences.ticks = false
            settings.subtitles = preferences
        }
        let picture = try #require(page.video.pictureTime)
        let watch = AnswerWatch(chat: page.chat, listening: page.listening, viewer: "me", streamer: "lumenfox", store: page.store, looks: page.looks)
        await arrive([message("other", at: picture - 5, "does the parry window change on hard mode")], in: page)
        page.listening.listener.clauses.send(SpokenClause(text: "Does the parry window change on hard mode?", from: picture - 1, to: picture))
        try await Task.sleep(for: .milliseconds(500))
        #expect(await marks(in: page).isEmpty)
        watch.stop()
    }

    @Test func theSwitchEndsTheListeningThatAMessageBegan() async throws {
        let page = try await page(.live(login: "lumenfox"))
        let picture = try #require(page.video.pictureTime)
        let watch = AnswerWatch(chat: page.chat, listening: page.listening, viewer: "me", streamer: "lumenfox", store: page.store, looks: page.looks)
        await arrive([message("own", by: "me", at: picture, "which shield would you take for a first run?")], in: page)
        #expect(page.listening.needs(.answers))
        page.store.update { settings in
            var preferences = settings.subtitlePreferences
            preferences.ticks = false
            settings.subtitles = preferences
        }
        #expect(!page.listening.needs(.answers) && page.listening.needs(.subtitles))
        watch.stop()
    }

    /// A model whose download failed for a moment is waited for as before once it goes on.
    @Test func aDownloadThatGoesOnByItselfIsWaitedForAgain() async throws {
        let page = try await page(.live(login: "lumenfox")), spoken = Locale(identifier: "es-ES")
        let watch = AnswerWatch(chat: page.chat, listening: page.listening, viewer: "me", streamer: "lumenfox", store: page.store, looks: page.looks)
        watch.allowModel()
        var waits: [Bool] = []
        for status: ListeningController.Status in [.downloading(spoken, 0), .failed, .downloading(spoken, 0.4), .listening] {
            page.listening.pose(status)
            try await Task.sleep(for: .milliseconds(100))
            waits.append(watch.isBringingModel)
        }
        #expect(waits == [true, false, true, false])
        #expect(page.listening.needs(.answers))
        watch.stop()
    }

    /// The messages that came before anybody knew the language are compared once it is known.
    @Test func aReplayWaitsForTheLanguageWithoutPilingUp() async throws {
        let page = try await page(.vod(id: "1"))
        page.listening.listener.pose([], in: .init(spoken: Locale(identifier: "en-US"), read: nil))
        page.video.lastProgress = PlaybackProgress(current: 100, duration: 7200, isLive: false)
        let watch = PastAnswerWatch(chat: page.chat, listening: page.listening, streamer: "lumenfox", store: page.store, looks: page.looks) {
            $0.timestamp.timeIntervalSince1970
        }
        let sent = message("first", at: 98, "which shield would you take for a first run")
        _ = await page.chat.store.append([sent])
        watch.take([sent])
        try await Task.sleep(for: .milliseconds(400))
        #expect(watch.waiting == 0)
        page.listening.listener.pose(
            [SpokenLine(id: 0, from: 102, to: 105, spoken: "Which shield would you take for a first run?", translation: nil)],
            in: .init(spoken: Locale(identifier: "en-US"), read: nil)
        )
        page.video.lastProgress = PlaybackProgress(current: 104, duration: 7200, isLive: false)
        #expect(await waitForMarks(["first"], in: page) == ["first"])
        watch.stop()
    }

    @Test func aReplayIsMarkedAsThePictureComesToIt() async throws {
        let page = try await page(.vod(id: "1"))
        page.listening.listener.pose([
            SpokenLine(id: 0, from: 100, to: 103, spoken: "Hello everyone, welcome back to the stream.", translation: nil),
            SpokenLine(id: 0, from: 104, to: 107, spoken: "Which shield would you take for a first run?", translation: nil),
            SpokenLine(id: 0, from: 160, to: 163, spoken: "Does the parry window change on hard mode?", translation: nil),
        ], in: .init(spoken: Locale(identifier: "en-US"), read: nil))
        let began = 1_000_000.0
        let watch = PastAnswerWatch(chat: page.chat, listening: page.listening, streamer: "lumenfox", store: page.store, looks: page.looks) {
            $0.timestamp.timeIntervalSince1970 - began
        }
        func show(_ messages: [ChatMessage], at second: Double) async {
            page.video.lastProgress = PlaybackProgress(current: second, duration: 7200, isLive: false)
            _ = await page.chat.store.append(messages)
            watch.take(messages)
            try? await Task.sleep(for: .milliseconds(400))
        }
        await show([message("first", at: began + 98, "which shield would you take for a first run")], at: 99)
        #expect(await marks(in: page).isEmpty)
        await show([], at: 102)
        #expect(await marks(in: page).isEmpty)
        page.video.lastProgress = PlaybackProgress(current: 104.5, duration: 7200, isLive: false)
        #expect(await waitForMarks(["first"], in: page) == ["first"])
        await show([message("second", at: began + 150, "does the parry window change on hard mode")], at: 158)
        #expect(await marks(in: page) == ["first"])
        page.video.lastProgress = PlaybackProgress(current: 160.2, duration: 7200, isLive: false)
        #expect(await waitForMarks(["first", "second"], in: page) == ["first", "second"])
        watch.stop()
    }

    @Test func aLineThePictureJumpedPastIsNotCompared() async throws {
        let page = try await page(.vod(id: "1"))
        page.listening.listener.pose(
            [SpokenLine(id: 0, from: 104, to: 107, spoken: "Which shield would you take for a first run?", translation: nil)],
            in: .init(spoken: Locale(identifier: "en-US"), read: nil)
        )
        let watch = PastAnswerWatch(chat: page.chat, listening: page.listening, streamer: "lumenfox", store: page.store, looks: page.looks)
        page.video.lastProgress = PlaybackProgress(current: 112, duration: 7200, isLive: false)
        let asked = [message("first", at: 98, "which shield would you take for a first run")]
        _ = await page.chat.store.append(asked)
        watch.take(asked)
        try await Task.sleep(for: .milliseconds(600))
        #expect(await marks(in: page).isEmpty)
        watch.stop()
    }

    @Test func theSignFollowsTheLook() async throws {
        let page = try await page(.vod(id: "1"))
        page.listening.listener.pose(
            [SpokenLine(id: 0, from: 104, to: 107, spoken: "Which shield would you take for a first run?", translation: nil)],
            in: .init(spoken: Locale(identifier: "en-US"), read: nil)
        )
        page.looks.poseForScreenshots(try #require(SubtitleLook.template(id: "sakura")))
        let watch = PastAnswerWatch(chat: page.chat, listening: page.listening, streamer: "lumenfox", store: page.store, looks: page.looks)
        page.video.lastProgress = PlaybackProgress(current: 104.6, duration: 7200, isLive: false)
        let asked = [message("first", at: 98, "which shield would you take for a first run")]
        _ = await page.chat.store.append(asked)
        watch.take(asked)
        #expect(await waitForMarks(["first"], in: page) == ["first"])
        let mark = await page.chat.store.snapshot().rows.first?.message.readAloud?.mark
        #expect(mark == SubtitleLook.template(id: "sakura")?.mark && mark != .tick)
        watch.stop()
    }
}

private extension AnswerWatch.Own {
    var moment: ReadAloud {
        switch self {
        case .coming(let moment), .read(let moment): moment
        }
    }
}
