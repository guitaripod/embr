import Foundation
import Testing
@testable import EmbrCore

@Suite("Reply threads")
struct ChatThreadTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func user(_ name: String) -> ChatUser {
        ChatUser(id: "id-\(name)", login: name, displayName: name.capitalized, color: ChatColor(hex: "#FF0000"))
    }

    private func message(_ id: String, by name: String, at second: Int, text: String = "hi", replyTo parent: ChatMessage? = nil, thread: String? = nil) -> ChatMessage {
        ChatMessage(
            id: id,
            channelID: "c",
            timestamp: Self.start.addingTimeInterval(TimeInterval(second)),
            author: user(name),
            fragments: [.text(text)],
            reply: parent.map {
                ReplyContext(
                    parentMessageID: $0.id, parentUserID: $0.author.id, parentLogin: $0.author.login,
                    parentDisplayName: $0.author.displayName, parentText: $0.plainText, threadParentMessageID: thread
                )
            }
        )
    }

    @Test func gathersRepliesToRepliesUnderTheirRootOldestFirst() {
        let root = message("r", by: "ana", at: 0, text: "who is winning")
        let first = message("a", by: "bo", at: 5, replyTo: root)
        let nested = message("b", by: "cy", at: 9, replyTo: first)
        let other = message("x", by: "dee", at: 7)
        let thread = ChatThread(rootID: "r", in: [nested, other, root, first])
        #expect(thread?.root == root)
        #expect(thread?.replies.map(\.id) == ["a", "b"])
        #expect(thread?.participantCount == 3)
        #expect(thread?.isRootRecalled == false)
    }

    @Test func followsTwitchsThreadParentEvenWhenTheChainIsBroken() {
        let root = message("r", by: "ana", at: 0)
        let missing = message("gone", by: "bo", at: 2, replyTo: root, thread: "r")
        let reply = message("c", by: "cy", at: 4, replyTo: missing, thread: "r")
        #expect(ChatThread(rootID: "r", in: [root, reply])?.replies.map(\.id) == ["c"])
    }

    @Test func recallsAGoneRootFromTheReplyThatQuotedItInItsAuthorsColors() {
        let root = message("r", by: "ana", at: 0, text: "first!")
        let later = message("l", by: "ana", at: 30, text: "still here")
        let reply = message("a", by: "bo", at: 5, replyTo: root)
        let thread = ChatThread(rootID: "r", in: [reply, later])
        #expect(thread?.isRootRecalled == true)
        #expect(thread?.root?.plainText == "first!")
        #expect(thread?.root?.author == later.author)
    }

    @Test func isNothingWithoutTheRootOrAReply() {
        #expect(ChatThread(rootID: "r", in: [message("x", by: "ana", at: 0)]) == nil)
    }

    @Test func aMessageWithoutRepliesIsAThreadOfItsOwn() {
        let thread = ChatThread(rootID: "r", in: [message("r", by: "ana", at: 0)])
        #expect(thread?.replies.isEmpty == true)
        #expect(thread?.participantCount == 1)
    }

    @Test func aReplyLoopEnds() {
        let a = message("a", by: "ana", at: 0, replyTo: message("b", by: "bo", at: 0))
        let b = message("b", by: "bo", at: 1, replyTo: a)
        #expect(ChatThread.rootID(of: a, in: ["a": a, "b": b]) != nil)
    }

    @Test func dropsTheReplyLineButKeepsTheTranslation() {
        var reply = message("a", by: "bo", at: 5, replyTo: message("r", by: "ana", at: 0))
        reply.translation = "hei"
        let bare = reply.withoutReplyLine()
        #expect(bare.reply == nil)
        #expect(bare.translation == "hei")
        #expect(bare.id == "a")
    }

    @Test func indexCountsRepliesAndFindsEachOnesThread() {
        let root = message("r", by: "ana", at: 0)
        let first = message("a", by: "bo", at: 1, replyTo: root)
        let nested = message("b", by: "cy", at: 2, replyTo: first)
        var index = ChatThreadIndex()
        index.record([root, first, nested, first])
        #expect(index.replyCount(of: "r") == 2)
        #expect(index.threadID(of: "b") == "r")
        #expect(index.threadID(of: "r") == "r")
        #expect(index.threadID(of: "x") == nil)
    }

    @Test func indexStaysWithinItsCapacityAndForgetsTheOldest() {
        let root = message("r", by: "ana", at: 0)
        var index = ChatThreadIndex(capacity: 10)
        index.record((0..<25).map { message("m\($0)", by: "bo", at: $0, replyTo: root) })
        #expect(index.replyCount(of: "r") <= 10)
        #expect(index.threadID(of: "m24") == "r")
        #expect(index.threadID(of: "m0") == nil)
    }
}
