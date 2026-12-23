import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

/// The subtitles of a page and the list of what was said on it, without a stream to listen to.
@MainActor
struct SubtitleControllerTests {
    private struct Page {
        let video: VideoViewController
        let listening: ListeningController
        let subtitles: SubtitleController
        let store: SettingsStore
    }

    private static let start = Date().timeIntervalSince1970 - 3725

    private func page(
        speaking language: String?, source: VideoSource = .live(login: "lumenfox"), player: VideoPlaying? = nil
    ) throws -> Page {
        let name = "SubtitleControllerTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        let store = SettingsStore(defaults: defaults)
        let video = VideoViewController(source: source, player: player ?? DemoVideoPlayer(), store: store, active: false)
        video.loadViewIfNeeded()
        let listening = ListeningController(page: video, store: store)
        listening.isPosed = true
        let subtitles = SubtitleController(page: video, listening: listening, store: store)
        listening.setTwitchLanguage(language)
        subtitles.setListOpen(false)
        return Page(video: video, listening: listening, subtitles: subtitles, store: store)
    }

    private func settled(_ page: Page) async {
        for _ in 0 ..< 5 {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func aChoiceIsKeptForStreamsOfItsKind() async throws {
        let page = try page(speaking: "ja")
        await settled(page)
        #expect(page.subtitles.choice == .off)
        page.subtitles.choose(.translated("en"))
        await settled(page)
        #expect(page.subtitles.choice == .translated("en"))
        #expect(page.listening.needs(.subtitles))
        #expect(page.store.current.subtitlePreferences.foreign == "to:en")
        #expect(page.store.current.subtitlePreferences.own == nil)
    }

    @Test func aStreamsOwnCaptionsGiveWayWhileThereAreWordsOfOurs() async throws {
        let hls = HLSVideoPlayer()
        let page = try page(speaking: "ja", player: hls)
        let window = onScreen(page, size: CGSize(width: 390, height: 220), controls: false)
        page.listening.pose(.starting)
        page.subtitles.choose(.translated("en"))
        await settled(page)
        #expect(!hls.withholdsOwnCaptions && hls.player.appliesMediaSelectionCriteriaAutomatically)
        page.listening.pose(.listening)
        await settled(page)
        #expect(hls.withholdsOwnCaptions && !hls.player.appliesMediaSelectionCriteriaAutomatically)
        page.video.view.frame.size = CGSize(width: 100, height: 56)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(!hls.withholdsOwnCaptions)
        page.video.view.frame.size = CGSize(width: 390, height: 220)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(hls.withholdsOwnCaptions)
        page.subtitles.choose(.off)
        await settled(page)
        #expect(!hls.withholdsOwnCaptions && hls.player.appliesMediaSelectionCriteriaAutomatically)
        window.isHidden = true
    }

    @Test func thePictureIsKeptBackOnlyWhileWordsCome() async throws {
        let hls = HLSVideoPlayer()
        for _ in 0 ..< 2 { hls.pace.look(at: 8) }
        let page = try page(speaking: "ja", player: hls)
        page.listening.pose(.listening)
        page.subtitles.choose(.asSpoken)
        page.listening.needed.send(11)
        await settled(page)
        #expect(hls.pace.needed == 11 && page.subtitles.delay == 3)
        for status in [ListeningController.Status.failed, .unsure(Locale(identifier: "ja-JP")), .needsMobileData] {
            page.listening.pose(status)
            await settled(page)
            #expect(hls.pace.needed == nil && page.subtitles.delay == nil)
        }
        page.listening.pose(.starting)
        await settled(page)
        #expect(hls.pace.needed == 11 && page.subtitles.delay == 3)
        page.subtitles.setDeclinesDelay(true)
        #expect(hls.pace.needed == nil && page.subtitles.delay == 3)
    }

    @Test func aFloatingPictureIsKeptBackForItsWordsRightAway() async throws {
        let hls = HLSVideoPlayer()
        for _ in 0 ..< 2 { hls.pace.look(at: 8) }
        let page = try page(speaking: "ja", player: hls)
        let master = try #require(URL(string: "https://test.ttvnw.net/master.m3u8"))
        page.listening.streamLoaded(PlaybackResolution(masterPlaylistURL: master), isLive: true)
        page.listening.pose(.listening)
        page.subtitles.choose(.asSpoken)
        let now = Date().timeIntervalSince1970
        for id in 0 ..< 14 {
            let picture = id == 0 ? now - 30 : now - 8
            page.listening.listener.lines.send(SpokenLine(id: id, from: now - 6, to: now - 4, spoken: "", translation: nil, ready: picture))
        }
        await settled(page)
        #expect(hls.pace.needed == 6.5 && page.subtitles.delay == nil)
        page.listening.isFloating = true
        #expect(page.listening.needed.value == 6.5 + CaptionTrack.lead && page.subtitles.delay == 2)
        page.subtitles.landFloatingPicture()
        #expect(page.listening.needed.value == 6.5 && page.subtitles.delay == nil)
    }

    @Test func turningHyperOnAgainEndsTheWaitForWords() async throws {
        let page = try page(speaking: "ja")
        page.subtitles.choose(.asSpoken)
        page.subtitles.setWaitsForWords(true)
        page.store.update { $0.hyperLowLatency = false }
        #expect(page.subtitles.waitsForWords)
        page.store.update { $0.hyperLowLatency = true }
        #expect(!page.subtitles.waitsForWords)
    }

    @Test func theShortcutBringsBackWhatWasOn() async throws {
        let page = try page(speaking: "ja")
        await settled(page)
        page.subtitles.choose(.asSpoken)
        page.subtitles.toggle()
        await settled(page)
        #expect(page.subtitles.choice == .off)
        #expect(!page.listening.needs(.subtitles))
        page.subtitles.toggle()
        await settled(page)
        #expect(page.subtitles.choice == .asSpoken)
    }

    @Test func theListListensByItselfAndStopsWithIt() async throws {
        let page = try page(speaking: "ja")
        await settled(page)
        page.subtitles.setListOpen(true)
        #expect(page.listening.needs(.list) && !page.listening.needs(.subtitles))
        #expect(page.listening.listener.lookBack > 0)
        page.subtitles.choose(.translated("en"))
        await settled(page)
        #expect(page.listening.listener.lookBack == 0)
        page.subtitles.choose(.off)
        await settled(page)
        #expect(page.listening.isNeeded)
        page.subtitles.setListOpen(false)
        #expect(!page.listening.isNeeded)
    }

    @Test func bothLanguagesOfALineAreMasked() async throws {
        let page = try page(speaking: "es")
        page.store.update { $0.mutedKeywords = ["secret"] }
        await settled(page)
        page.subtitles.choose(.translated("en"))
        await settled(page)
        let line = SpokenLine(id: 0, from: 0, to: 1, spoken: "eres un maricón secret", translation: .init("you are a faggot, secret", in: "en"))
        #expect(page.subtitles.text(of: line) == "you are a •••, •••")
        #expect(page.subtitles.spokenText(of: line) == "eres un ••• •••")
    }

    @Test func aLineIsReadInTheLanguageThatWasPicked() async throws {
        let page = try page(speaking: "es")
        page.store.update { $0.mutedKeywords = ["secreto"] }
        await settled(page)
        let told = SpokenLine(id: 0, from: 0, to: 1, spoken: "es un secreto", translation: .init("it's a secret", in: "en"))
        let untold = SpokenLine(id: 1, from: 1, to: 2, spoken: "otro secreto", translation: nil)
        page.subtitles.choose(.translated("en"))
        await settled(page)
        #expect(page.subtitles.text(of: told) == "it's a secret" && page.subtitles.isTranslated(told))
        #expect(page.subtitles.text(of: untold) == "otro •••" && !page.subtitles.isTranslated(untold))
        page.subtitles.choose(.asSpoken)
        await settled(page)
        #expect(page.subtitles.text(of: told) == "es un •••" && !page.subtitles.isTranslated(told))
        page.subtitles.choose(.translated("de"))
        await settled(page)
        #expect(page.subtitles.text(of: told) == "es un •••")
    }

    /// Says what it was given in capital letters, a word of its own in front of a sentence that begins anew.
    private final actor Shouter: LineTranslating {
        private var isNew = true

        func translate(_ clause: String) async -> String? {
            defer { isNew = false }
            return (isNew ? "NEW: " : "") + clause.uppercased()
        }

        func breakOff() async { isNew = true }
    }

    @Test func whatWasSaidStaysWhenItIsReadInAnotherLanguage() async throws {
        let page = try page(speaking: "es")
        let listener = page.listening.listener, live = try #require(page.video.pictureTime)
        let lines = (0 ..< 300).map { SpokenLine(id: $0, from: live - 1450 + Double($0) * 5, to: live - 1447 + Double($0) * 5, spoken: "línea \($0)", translation: nil) }
        listener.pose(lines, in: .init(spoken: Locale(identifier: "es-ES"), read: nil))
        listener.makeTranslator = { _, _ in Shouter() }
        listener.read(in: Locale.Language(identifier: "en"))
        for _ in 0 ..< 60 where listener.ledger.lines[96].translation == nil { try await Task.sleep(for: .milliseconds(20)) }
        let told = listener.ledger.lines
        #expect(told.map(\.spoken) == lines.map(\.spoken))
        #expect(told[299].text(in: "en") == "LÍNEA 299")
        #expect(told.filter { $0.text(in: "en").hasPrefix("NEW: ") }.count == 18)
        #expect(told[80].translation == nil && told[100].translation != nil)
        listener.read(in: nil)
        #expect(listener.languages?.read == nil && listener.ledger.lines.count == 300)
        #expect(listener.ledger.lines[299].text(in: nil) == "línea 299")
        listener.stop()
    }

    /// Takes its time, and counts.
    private final actor SlowTranslator: LineTranslating {
        private(set) var count = 0

        func translate(_ clause: String) async -> String? {
            count += 1
            try? await Task.sleep(for: .milliseconds(30))
            return clause
        }

        func breakOff() async {}
    }

    @Test func nothingIsRetoldOnceItIsForgottenOrThePageHasStopped() async throws {
        let page = try page(speaking: "es")
        let listener = page.listening.listener, live = try #require(page.video.pictureTime)
        let lines = (0 ..< 100).map { SpokenLine(id: $0, from: live - 500 + Double($0) * 5, to: live - 497 + Double($0) * 5, spoken: "línea \($0)", translation: nil) }
        for end in [listener.forget, listener.stop] {
            let slow = SlowTranslator()
            listener.makeTranslator = { _, _ in slow }
            listener.pose(lines, in: .init(spoken: Locale(identifier: "es-ES"), read: nil))
            listener.read(in: Locale.Language(identifier: "en"))
            for _ in 0 ..< 100 where await slow.count == 0 { try await Task.sleep(for: .milliseconds(10)) }
            end()
            try await Task.sleep(for: .milliseconds(100))
            let count = await slow.count
            #expect(count > 0 && count < 50)
            try await Task.sleep(for: .milliseconds(200))
            #expect(await slow.count == count)
        }
    }

    /// Puts the page's picture on a screen of `size`, with its controls up or not.
    private func onScreen(_ page: Page, size: CGSize, controls: Bool) -> UIWindow {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = page.video
        window.isHidden = false
        window.layoutIfNeeded()
        if controls { page.video.overlay.showControls(thenHide: false) } else { page.video.overlay.hideControls() }
        return window
    }

    @Test func aLineThatIsReadyIsShownAtOnce() async throws {
        let page = try page(speaking: "en")
        let window = onScreen(page, size: CGSize(width: 402, height: 226), controls: false)
        await settled(page)
        let live = try #require(page.video.pictureTime)
        let line = SpokenLine(id: 0, from: live - 1, to: live + 60, spoken: "here it is", translation: nil, ready: live - 2)
        page.subtitles.choose(.asSpoken)
        try await Task.sleep(for: .milliseconds(300))
        let words = try #require(page.video.view.subviews.compactMap { $0 as? SubtitleView }.first)
        let notes = page.video.view.subviews.compactMap { $0 as? PlayerPill }
        #expect(words.isHidden && notes.contains { $0.content != nil })
        page.listening.listener.pose([line], in: .init(spoken: Locale(identifier: "en-US"), read: nil))
        try await Task.sleep(for: .milliseconds(300))
        #expect(!words.isHidden && words.painter.blocks.first?.rows == ["here it is"])
        #expect(notes.allSatisfy { $0.content == nil })
        window.isHidden = true
    }

    @Test(arguments: [(CGSize(width: 402, height: 226), true), (CGSize(width: 1000, height: 563), false)])
    func theMiddleButtonsStepAsideOnASmallPicture(size: CGSize, steps: Bool) async throws {
        let page = try page(speaking: "en")
        let window = onScreen(page, size: size, controls: true)
        await settled(page)
        #expect(page.video.overlay.middleStep.constant == 0)
        page.subtitles.choose(.asSpoken)
        try await Task.sleep(for: .milliseconds(300))
        #expect((page.video.overlay.middleStep.constant < 0) == steps)
        page.subtitles.choose(.off)
        try await Task.sleep(for: .milliseconds(100))
        #expect(page.video.overlay.middleStep.constant == 0)
        window.isHidden = true
    }

    @Test func timesAreToldFromTheStartOfTheRecordingOrTheStream() async throws {
        let live = try page(speaking: "en")
        let zero = try #require(live.video.rewinding?.recordingStart)
        #expect(live.subtitles.time(of: zero + 65.9) == "1:05")
        #expect(live.subtitles.time(of: zero + 3725) == "1:02:05")
        #expect(live.subtitles.time(of: zero - 10) == "0:00")
    }

    @Test func aLineCanBeGoneBackToWhileTheStreamReachesIt() async throws {
        let page = try page(speaking: "en")
        let live = try #require(page.video.pictureTime)
        #expect(page.video.reaches(live - 60))
        #expect(!page.video.reaches(live - 20_000))
        #expect(!page.video.isBehind)
        page.video.go(to: live - 60)
        #expect(page.video.isBehind)
        #expect(abs((page.video.pictureTime ?? 0) - (live - 60)) < 1)
        #expect((page.video.lastSeen ?? 0) > live - 1)
        page.video.goLive()
        #expect(!page.video.isBehind)
    }

    @Test func theListFollowsThePictureBackAndForth() async throws {
        let page = try page(speaking: "en")
        let live = try #require(page.video.pictureTime)
        let script = (0 ..< 30).map { SpokenLine(id: $0, from: live - 100 + Double($0) * 5, to: live - 97 + Double($0) * 5, spoken: "line \($0)", translation: nil) }
        page.listening.listener.pose(script, in: .init(spoken: Locale(identifier: "en-US"), read: nil))
        let list = SaidListViewController(subtitles: page.subtitles)
        list.loadViewIfNeeded()
        list.view.frame = CGRect(x: 0, y: 0, width: 380, height: 560)
        let table = try #require(list.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(table.numberOfItems(inSection: 0) == 1 + 21)
        #expect(list.contentUnavailableConfiguration == nil)
        let wayBack = try #require(list.navigationItem.leftBarButtonItem)
        #expect(wayBack.isHidden)
        if #available(iOS 26.0, *) { #expect(list.navigationItem.subtitle == SubtitleCopy.listHint) }
        page.video.goBack(to: live - 50)
        list.updateSearchResults(for: { let search = UISearchController(); search.searchBar.text = "line 1"; return search }())
        #expect(table.numberOfItems(inSection: 0) == 11)
        #expect(!wayBack.isHidden)
        if #available(iOS 26.0, *) { #expect(list.navigationItem.subtitle == nil) }
        list.updateSearchResults(for: { let search = UISearchController(); search.searchBar.text = "nobody said this"; return search }())
        #expect(table.numberOfItems(inSection: 0) == 0)
    }

    @Test func theListIsWrittenAnewInAnotherLanguage() async throws {
        let page = try page(speaking: "es")
        await settled(page)
        page.subtitles.choose(.translated("en"))
        await settled(page)
        let live = try #require(page.video.pictureTime)
        let line = SpokenLine(id: 0, from: live - 20, to: live - 17, spoken: "hola a todos", translation: .init("hello everyone", in: "en"))
        page.listening.listener.pose([line], in: .init(spoken: Locale(identifier: "es-ES"), read: nil))
        let list = SaidListViewController(subtitles: page.subtitles)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 380, height: 560))
        window.rootViewController = list
        window.isHidden = false
        window.layoutIfNeeded()
        func words() -> [String] {
            let table = list.view.subviews.compactMap { $0 as? UICollectionView }.first
            return table?.visibleCells.compactMap { ($0 as? SaidLineCell)?.accessibilityLabel } ?? []
        }
        #expect(words().contains { $0.contains("hello everyone") })
        page.subtitles.choose(.asSpoken)
        try await Task.sleep(for: .milliseconds(600))
        #expect(words().contains { $0.contains("hola a todos") } && !words().contains { $0.contains("hello everyone") })
        window.isHidden = true
    }
}
