import EmbrCore
import Foundation
import Testing
import UIKit

@testable import Embr

/// The chat's list while its picture is back in the stream.
@MainActor
struct PastChatListTests {
    private let recording = RunningRecording(id: "1", createdAt: Date(timeIntervalSinceNow: -7200))
    private var zero: Double { recording.createdAt.timeIntervalSince1970 }

    private func store(muting terms: [String] = []) async -> MessageStore {
        let store = MessageStore(settings: .default, currentUserLogin: nil, filter: ContentFilter(userTerms: terms))
        _ = await store.updateWidth(320)
        return store
    }

    private func message(_ number: Int, at second: Double, by user: String = "7", saying text: String? = nil) -> ChatMessage {
        ChatMessage(
            id: "m\(number)", channelID: "c", timestamp: recording.createdAt.addingTimeInterval(second),
            author: ChatUser(id: user, login: "u\(user)", displayName: "U\(user)"), fragments: [.text(text ?? "line \(number)")]
        )
    }

    /// Twenty minutes of live chat, a line every ten seconds, from an hour and a half into the stream.
    private func live(_ store: MessageStore) async {
        _ = await store.append((0..<120).map { message($0 + 1000, at: 5400 + Double($0) * 10) })
    }

    @Test func goesBackAndComesBackWithWhatArrivedMeanwhile() async throws {
        let store = await store()
        await live(store)
        let step = await store.showPast(at: zero + 6000, recording: nil)
        let past = try #require(step.snapshot)
        #expect(past.rows.last?.id == "m1060")
        #expect(past.relayout && !past.isPaused)
        #expect(past.rows.allSatisfy { $0.laidOut != nil })
        let arrived = await store.append([message(2000, at: 6600)])
        #expect(arrived == nil)
        let later = await store.showPast(at: zero + 6010, recording: nil)
        #expect(later.snapshot?.rows.last?.id == "m1061")
        let nothing = await store.showPast(at: zero + 6010.25, recording: nil)
        #expect(nothing.snapshot == nil)
        let back = try #require(await store.showLive())
        #expect(back.rows.last?.id == "m2000")
        #expect(back.relayout && back.newCount == 0)
        #expect(await store.showLive() == nil)
    }

    @Test func asksTheRecordingForWhatWasWrittenBeforeThePage() async throws {
        let store = await store(muting: ["spoiler"])
        await live(store)
        _ = await store.setBlocked(["9"])
        let step = await store.showPast(at: zero + 600, recording: recording)
        let ask = try #require(step.ask)
        #expect(step.snapshot == nil)
        #expect(ask.offset == 599)
        let page = RecordedChatPage(
            messages: [message(1, at: 590), message(2, at: 595, by: "9"), message(3, at: 598, saying: "a spoiler here"), message(4, at: 599), message(5, at: 604)],
            hasEarlier: false, hasLater: true
        )
        let filled = await store.take(page, for: ask)
        #expect(filled.snapshot?.rows.map(\.id) == ["m1", "m4"])
        let on = await store.showPast(at: zero + 604.5, recording: recording)
        #expect(on.snapshot?.rows.map(\.id) == ["m1", "m4", "m5"])
        #expect(on.snapshot?.relayout == false)
    }

    /// The live chat would give away what the picture has not come to.
    @Test func theLiveChatGivesWayWhenThePageOfTheRecordingIsLate() async throws {
        let store = await store()
        await live(store)
        let first = await store.showPast(at: zero + 600, recording: recording)
        let ask = try #require(first.ask)
        #expect(first.snapshot == nil)
        let second = await store.showPast(at: zero + 600.25, recording: recording)
        #expect(second.snapshot?.rows.isEmpty == true)
        #expect(second.snapshot?.emptiness == .loading && second.snapshot?.relayout == true)
        #expect(await store.showPast(at: zero + 600.5, recording: recording).snapshot == nil)
        let page = RecordedChatPage(messages: [message(1, at: 590), message(2, at: 604)], hasEarlier: false, hasLater: true)
        #expect(await store.take(page, for: ask).snapshot?.rows.map(\.id) == ["m1"])
        #expect(await store.showLive()?.rows.last?.id == "m1119")
    }

    @Test func readingFurtherAndFurtherBackEndsSomewhere() async throws {
        let store = await store()
        _ = await store.append((0..<4500).map { message($0, at: Double($0)) })
        _ = await store.showPast(at: zero + 4400, recording: nil)
        var shown = try #require(await store.setPaused(true)).rows.count
        for _ in 0..<50 {
            guard let snapshot = await store.showOlder().snapshot else { break }
            #expect(snapshot.rows.count > shown)
            shown = snapshot.rows.count
        }
        #expect(shown == 3 * ChatTimeline.layoutWindow)
        #expect(await store.showOlder().snapshot == nil)
    }

    @Test func saysWhetherAnEmptyListIsStillLoading() async throws {
        let store = await store()
        await live(store)
        let step = await store.showPast(at: zero + 60, recording: recording)
        let ask = try #require(step.ask)
        let empty = await store.take(RecordedChatPage(messages: [], hasEarlier: false, hasLater: false), for: ask)
        #expect(empty.snapshot?.rows.isEmpty == true)
        #expect(empty.snapshot?.emptiness == .nothingWritten)
        #expect(empty.ask == nil)
    }

    @Test func readingBackCountsWhatThePictureBrings() async throws {
        let store = await store()
        await live(store)
        _ = await store.showPast(at: zero + 6000, recording: nil)
        _ = await store.setPaused(true)
        let step = await store.showPast(at: zero + 6006, recording: nil)
        #expect(step.snapshot == nil)
        let on = await store.showPast(at: zero + 6010, recording: nil)
        #expect(on.snapshot?.isPaused == true)
        #expect(on.snapshot?.newCount == 1)
        #expect(on.snapshot?.rows.last?.id == "m1060")
        let jumped = await store.showPast(at: zero + 5700, recording: nil)
        #expect(jumped.snapshot?.isPaused == false)
        #expect(jumped.snapshot?.rows.last?.id == "m1030")
    }

    @Test func aRemovedMessageIsRemovedInBothChats() async throws {
        let store = await store()
        await live(store)
        _ = await store.showPast(at: zero + 6000, recording: nil)
        let snapshot = try #require(await store.applyModeration(.deleted, messageID: "m1060"))
        #expect(snapshot.rows.last?.message.moderation == .deleted)
        #expect(await store.clearChat() == nil)
        let back = try #require(await store.showLive())
        #expect(back.rows.allSatisfy { $0.message.moderation == .deleted })
    }

    /// Never answers for the first moment it is asked for, and at once for every other.
    private final actor StuckReader: RecordedChatReading {
        private(set) var asked: [Int] = []

        func page(of recording: RunningRecording, at offset: Int, channelID: String) async throws -> RecordedChatPage {
            asked.append(offset)
            if offset == asked.first { try await Task.sleep(for: .seconds(60)) }
            let message = ChatMessage(
                id: "at \(offset)", channelID: "c", timestamp: recording.createdAt.addingTimeInterval(Double(offset) - 1),
                author: ChatUser(id: "7", login: "u7", displayName: "U7"), fragments: [.text("hello")]
            )
            return RecordedChatPage(messages: [message], hasEarlier: false, hasLater: false)
        }
    }

    @Test func aJumpDoesNotWaitForThePageOfTheMomentBefore() async throws {
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: false, mode: .sample)
        let model = ChatViewModel(room: room, currentUserLogin: "me"), reader = StuckReader()
        let chat = ChatViewController(viewModel: model, isAnonymous: true)
        chat.loadViewIfNeeded()
        var place = PastPlace(moment: zero + 600, behind: 6000, recording: recording)
        let past = PastChatController(chat: chat, reader: reader, place: { place }, goLive: {})
        past.update()
        for _ in 0 ..< 100 where await reader.asked.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await reader.asked == [603])
        place = PastPlace(moment: zero + 300, behind: 6300, recording: recording)
        for _ in 0 ..< 100 where await model.store.snapshot().rows.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(await model.store.snapshot().rows.map(\.id) == ["at 303"])
        #expect(await reader.asked.prefix(2) == [603, 303])
        past.stop()
    }

    @Test(arguments: [true, false])
    func theWordsStayClearOfTheCameraAtTheSide(isSignedIn: Bool) throws {
        let channel = ChannelInfo(id: "c", broadcasterLogin: "lumenfox", broadcasterName: "LumenFox", gameID: "", gameName: "", title: "", language: "en")
        let room = AppContainer.shared.makeChatRoom(channel: channel, loggedIn: isSignedIn, mode: .sample)
        let chat = ChatViewController(viewModel: ChatViewModel(room: room, currentUserLogin: "me"), isAnonymous: !isSignedIn)
        chat.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 874, height: 230))
        window.rootViewController = chat
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let list = try #require(chat.view.subviews.compactMap { $0 as? UICollectionView }.first)
        #expect(list.frame.minX == chat.view.safeAreaInsets.left && list.frame.minX >= 62)
        #expect(list.frame.maxX == 874 - chat.view.safeAreaInsets.right)
        guard !isSignedIn else {
            let composer = try #require(chat.view.subviews.first { $0 is ChatInputView })
            #expect(composer.frame.minX == list.frame.minX && composer.frame.maxX == list.frame.maxX)
            return
        }
        let bar = try #require(chat.view.subviews.first { $0 is GuestChatBar }), row = try #require(bar.subviews.first)
        #expect(bar.frame.minX == 0 && bar.frame.maxX == 874 && bar.frame.maxY == 230)
        #expect(row.frame.minX == list.frame.minX && row.frame.maxX == list.frame.maxX)
        #expect(bar.frame.minY + row.frame.maxY == 230 - chat.view.safeAreaInsets.bottom)
    }

    @Test func thePillSaysWhichChatIsShownAndGivesWay() {
        let pill = PastChatPill()
        pill.show(.past)
        #expect(!pill.isHidden)
        #expect(pill.configuration?.title == String(localized: "Chat Replay"))
        pill.givesWay = true
        #expect(pill.isHidden)
        pill.givesWay = false
        pill.show(.live)
        #expect(pill.configuration?.title == String(localized: "Live Chat"))
        pill.show(nil)
        #expect(pill.isHidden)
    }
}
