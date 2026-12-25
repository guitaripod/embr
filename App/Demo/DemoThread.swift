#if DEBUG
import Foundation
import EmbrCore

/// A reply thread in the invented chat: a hot take a few messages up, four replies to it and to each other, and two
/// more arriving while the chat is open, so a thread has a story and something live to show.
enum DemoThread {
    /// What a thread is about: the take it hangs from, four answers and two that arrive while the chat is open.
    private struct Story {
        let root: String
        let answers: [String]
        let arriving: [String]
    }

    private static let rootDistance = 16
    private static let places: [(distance: Int, parent: Int)] = [(13, 16), (12, 13), (10, 16), (6, 12)]
    private static let arrivalTimes: [(delay: Double, chatter: Int)] = [(4.0, 3), (9.0, 6)]

    private static let boss = Story(
        root: "hot take: the second boss is harder than the final one",
        answers: [
            "no way, the final boss has three phases", "three phases with checkpoints though, the second one has none",
            "agreed, I died there 40 times last night", "checkpoints are the whole difference honestly"
        ],
        arriving: ["you're all forgetting the second boss can be cheesed with the bow", "@streamer settle it on stream, which one was harder?"]
    )
    private static let kitchen = Story(
        root: "hot take: the crust is the best part of a paella",
        answers: [
            "no way, it's the saffron broth", "the broth only gets that good because of the crust though",
            "agreed, I scrape the pan before anybody else can", "a wide pan is the whole difference honestly"
        ],
        arriving: ["you're all forgetting it has to rest for five minutes first", "@streamer settle it on stream, crust or broth?"]
    )
    private static let teatime = Story(
        root: "hot take: tea tastes better when it rains",
        answers: [
            "no way, a snow day wins", "snow days are for cocoa though, tea belongs to the rain",
            "agreed, I put the kettle on when I hear it start", "the right mug is the whole difference honestly"
        ],
        arriving: ["you're all forgetting the biscuits", "@streamer settle it on stream, rain or snow?"]
    )

    private static func story(on login: String) -> Story {
        switch login {
        case "paperlantern": kitchen
        case "kitsunetea": teatime
        default: boss
        }
    }

    /// The scripted line for the message at `distance` from the newest, replying to the message it answers.
    static func line(at distance: Int, on login: String, earlier: [ChatMessage], count: Int) -> (text: String, reply: ReplyContext?)? {
        let story = story(on: login)
        if distance == rootDistance { return (story.root, nil) }
        guard let place = places.firstIndex(where: { $0.distance == distance }) else { return nil }
        let parentIndex = count - places[place].parent
        let rootIndex = count - rootDistance
        guard earlier.indices.contains(parentIndex), earlier.indices.contains(rootIndex) else { return nil }
        return (address(earlier[parentIndex]) + story.answers[place], reply(to: earlier[parentIndex], root: earlier[rootIndex].id))
    }

    static func arrivals(for channel: ChannelInfo, into continuation: AsyncStream<ChatEvent>.Continuation) -> Task<Void, Never> {
        Task {
            let history = DemoChat.messages(for: channel)
            let rootIndex = history.count - rootDistance
            guard history.indices.contains(rootIndex) else { return }
            let root = history[rootIndex]
            var waited = 0.0
            for (offset, (time, text)) in zip(arrivalTimes, story(on: channel.broadcasterLogin).arriving).enumerated() {
                try? await Task.sleep(for: .seconds(time.delay - waited))
                waited = time.delay
                guard !Task.isCancelled else { return }
                let chatter = DemoChat.chatters[time.chatter % DemoChat.chatters.count]
                continuation.yield(.message(ChatMessage(
                    id: "demo-thread-\(channel.broadcasterLogin)-\(offset)",
                    channelID: channel.id,
                    timestamp: Date(),
                    author: DemoChat.user(chatter, index: time.chatter % DemoChat.chatters.count),
                    fragments: [.text(address(root) + text.replacingOccurrences(of: "@streamer", with: "@" + channel.broadcasterLogin))],
                    badges: DemoChatters.badges(of: chatter),
                    reply: reply(to: root, root: root.id)
                )))
            }
        }
    }

    /// The name Twitch puts in front of every reply.
    private static func address(_ parent: ChatMessage) -> String {
        "@\(parent.author.displayName) "
    }

    private static func reply(to parent: ChatMessage, root: String) -> ReplyContext {
        ReplyContext(
            parentMessageID: parent.id, parentUserID: parent.author.id, parentLogin: parent.author.login,
            parentDisplayName: parent.author.displayName, parentText: parent.plainText, threadParentMessageID: root
        )
    }
}
#endif
