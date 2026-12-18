#if DEBUG
import Foundation
import EmbrCore

/// A reply thread in the invented chat: a hot take a few messages up, four replies to it and to each other, and two
/// more arriving while the chat is open, so a thread has a story and something live to show.
enum DemoThread {
    private static let rootDistance = 16
    private static let rootText = "hot take: the second boss is harder than the final one"
    private static let lines: [(distance: Int, parent: Int, text: String)] = [
        (13, 16, "no way, the final boss has three phases"),
        (12, 13, "three phases with checkpoints though, the second one has none"),
        (10, 16, "agreed, I died there 40 times last night"),
        (6, 12, "checkpoints are the whole difference honestly")
    ]
    private static let live: [(delay: Double, chatter: Int, text: String)] = [
        (4.0, 3, "you're all forgetting the second boss can be cheesed with the bow"),
        (9.0, 6, "@lumenfox settle it on stream, which one was harder?")
    ]

    /// The scripted line for the message at `distance` from the newest, replying to the message it answers.
    static func line(at distance: Int, earlier: [ChatMessage], count: Int) -> (text: String, reply: ReplyContext?)? {
        if distance == rootDistance { return (rootText, nil) }
        guard let line = lines.first(where: { $0.distance == distance }) else { return nil }
        let parentIndex = count - line.parent
        let rootIndex = count - rootDistance
        guard earlier.indices.contains(parentIndex), earlier.indices.contains(rootIndex) else { return nil }
        return (line.text, reply(to: earlier[parentIndex], root: earlier[rootIndex].id))
    }

    static func arrivals(for channel: ChannelInfo, into continuation: AsyncStream<ChatEvent>.Continuation) -> Task<Void, Never> {
        Task {
            let history = DemoChat.messages(for: channel)
            let rootIndex = history.count - rootDistance
            guard history.indices.contains(rootIndex) else { return }
            let root = history[rootIndex]
            var waited = 0.0
            for (offset, line) in live.enumerated() {
                try? await Task.sleep(for: .seconds(line.delay - waited))
                waited = line.delay
                guard !Task.isCancelled else { return }
                let chatter = DemoChat.chatters[line.chatter % DemoChat.chatters.count]
                continuation.yield(.message(ChatMessage(
                    id: "demo-thread-\(channel.broadcasterLogin)-\(offset)",
                    channelID: channel.id,
                    timestamp: Date(),
                    author: DemoChat.user(chatter, index: line.chatter % DemoChat.chatters.count),
                    fragments: [.text(line.text.replacingOccurrences(of: "@lumenfox", with: "@" + channel.broadcasterLogin))],
                    badges: DemoChatters.badges(of: chatter),
                    reply: reply(to: root, root: root.id)
                )))
            }
        }
    }

    private static func reply(to parent: ChatMessage, root: String) -> ReplyContext {
        ReplyContext(
            parentMessageID: parent.id, parentUserID: parent.author.id, parentLogin: parent.author.login,
            parentDisplayName: parent.author.displayName, parentText: parent.plainText, threadParentMessageID: root
        )
    }
}
#endif
