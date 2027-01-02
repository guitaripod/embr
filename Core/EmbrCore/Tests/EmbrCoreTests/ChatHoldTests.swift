import Foundation
import Testing
@testable import EmbrCore

@Suite("ChatHold")
struct ChatHoldTests {
    private static let zero = Date(timeIntervalSince1970: 1_798_845_600)

    private func message(_ id: Int, from login: String = "someone", at seconds: Double, naming: String? = nil, answering: String? = nil) -> ChatMessage {
        ChatMessage(
            id: "\(id)", channelID: "1", timestamp: Self.zero.addingTimeInterval(seconds),
            author: ChatUser(id: login, login: login, displayName: login),
            fragments: [.text("hello")] + (naming.map { [.mention(MentionRef(userID: $0, login: $0, displayName: $0))] } ?? []),
            reply: answering.map { ReplyContext(parentMessageID: "0", parentUserID: $0, parentLogin: $0, parentDisplayName: $0, parentText: "") }
        )
    }

    private func at(_ seconds: Double) -> Date { Self.zero.addingTimeInterval(seconds) }

    private func hold(behind latency: Double) -> ChatHold {
        var hold = ChatHold(viewer: "Marcus")
        hold.follow(latency: latency)
        return hold
    }

    @Test("Chat waits until the picture is where it was for the people writing")
    func waits() {
        var hold = hold(behind: 14)
        #expect(hold.wait == 10)
        #expect(hold.take([message(1, at: 0)], now: at(0.3)).isEmpty)
        #expect(hold.release(now: at(9.9)).isEmpty)
        #expect(hold.release(now: at(10)).map(\.id) == ["1"])
        #expect(hold.waiting.isEmpty)
    }

    @Test("A TV as near as a phone holds nothing back")
    func near() {
        var hold = hold(behind: 5)
        #expect(hold.wait == 0)
        #expect(hold.take([message(1, at: 0)], now: at(0)).count == 1)
    }

    @Test("What the viewer writes, and what names or answers them, never waits")
    func conversation() {
        var hold = hold(behind: 20)
        let shown = hold.take([
            message(1, at: 0), message(2, from: "marcus", at: 0), message(3, at: 0, naming: "marcus"),
            message(4, at: 0, answering: "marcus"), message(5, at: 0, naming: "another"),
        ], now: at(0))
        #expect(shown.map(\.id) == ["2", "3", "4"])
        #expect(hold.waiting.map(\.id) == ["1", "5"])
    }

    @Test("Everything is shown once and in order, however the TV's distance moves")
    func nothingLost() {
        var hold = hold(behind: 12), shown: [Int] = []
        for id in 0..<2000 {
            let now = Double(id) * 0.25
            if id % 8 == 0 { hold.follow(latency: 15 + 9 * sin(now / 40)) }
            shown += hold.take([message(id, at: now)], now: at(now)).compactMap { Int($0.id) }
        }
        shown += hold.end().compactMap { Int($0.id) }
        #expect(shown == Array(0..<2000))
        #expect(hold.wait == 0)
    }

    @Test("The wait ignores a single odd measurement and small changes, and never passes its limit")
    func steady() {
        var hold = hold(behind: 14)
        for _ in 0..<4 { hold.follow(latency: 14) }
        hold.follow(latency: 300)
        #expect(hold.wait == 10)
        for _ in 0..<5 { hold.follow(latency: 14.6) }
        #expect(hold.wait == 10)
        for _ in 0..<5 { hold.follow(latency: 300) }
        #expect(hold.wait == ChatHold.most)
    }

    @Test("A message removed while it waits is never shown, and a flood keeps the newest")
    func removedAndBounded() {
        var hold = hold(behind: 14)
        _ = hold.take([message(1, at: 0), message(2, from: "spammer", at: 0), message(3, at: 0)], now: at(0))
        hold.drop { $0.author.login == "spammer" }
        #expect(hold.release(now: at(11)).map(\.id) == ["1", "3"])
        _ = hold.take((0..<5000).map { message($0, at: 20) }, now: at(20))
        #expect(hold.waiting.count == ChatHold.capacity && hold.waiting.last?.id == "4999")
    }
}
