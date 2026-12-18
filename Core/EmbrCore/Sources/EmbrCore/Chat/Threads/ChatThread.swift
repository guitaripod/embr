import Foundation

/// One reply thread as a chat holds it: the message it hangs from and every reply to it or to its replies, oldest
/// first. The root is rebuilt from a reply's quote of it when the message itself is no longer in the chat.
public struct ChatThread: Sendable, Equatable {
    public let rootID: String
    public let root: ChatMessage?
    /// The root was rebuilt from what a reply quoted, so it has the words but not the emotes or the time it was said.
    public let isRootRecalled: Bool
    public let replies: [ChatMessage]

    /// The people in the thread, the root's author included.
    public var participantCount: Int {
        Set(([root].compactMap { $0 } + replies).map { $0.author.id.isEmpty ? "login:" + $0.author.login.lowercased() : $0.author.id }).count
    }

    /// The thread hanging from `rootID` among `messages`, or nil when they hold neither the root nor any reply to it.
    public init?(rootID: String, in messages: [ChatMessage]) {
        let byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let replies = messages
            .filter { $0.reply != nil && Self.rootID(of: $0, in: byID) == rootID }
            .sorted { $0.timestamp < $1.timestamp }
        let found = byID[rootID]
        guard found != nil || !replies.isEmpty else { return nil }
        self.rootID = rootID
        self.replies = replies
        if let found {
            root = found
            isRootRecalled = false
        } else {
            root = Self.recall(rootID, from: replies, authors: messages)
            isRootRecalled = root != nil
        }
    }

    /// The message the thread of `message` hangs from: Twitch's thread parent when it names one, otherwise the
    /// first message up the chain of replies; nil for a message that answers nothing.
    public static func rootID(of message: ChatMessage, in messages: [String: ChatMessage]) -> String? {
        guard let reply = message.reply else { return nil }
        if let thread = reply.threadParentMessageID, !thread.isEmpty { return thread }
        var current = reply.parentMessageID
        var steps = 0
        while let parent = messages[current]?.reply, steps < 64 {
            if let thread = parent.threadParentMessageID, !thread.isEmpty { return thread }
            current = parent.parentMessageID
            steps += 1
        }
        return current
    }

    /// The root as the first reply that answered it quoted it, in the colors and badges its author chats with.
    private static func recall(_ rootID: String, from replies: [ChatMessage], authors messages: [ChatMessage]) -> ChatMessage? {
        guard let quoting = replies.first(where: { $0.reply?.parentMessageID == rootID }), let quote = quoting.reply else { return nil }
        let known = messages.last { !quote.parentUserID.isEmpty && $0.author.id == quote.parentUserID }
        return ChatMessage(
            id: rootID,
            channelID: quoting.channelID,
            timestamp: quoting.timestamp,
            author: known?.author ?? ChatUser(id: quote.parentUserID, login: quote.parentLogin, displayName: quote.parentDisplayName),
            fragments: [.text(quote.parentText)],
            badges: known?.badges ?? []
        )
    }
}

/// Which thread each reply belongs to and how many replies each thread has, kept as messages arrive so a message's
/// menu can offer its thread without searching the chat.
public struct ChatThreadIndex: Sendable {
    private var rootByMessage: [String: String] = [:]
    private var replyCounts: [String: Int] = [:]
    private var order: [String] = []
    private let capacity: Int

    public init(capacity: Int = 20_000) {
        self.capacity = capacity
    }

    public mutating func record(_ messages: [ChatMessage]) {
        for message in messages {
            guard let reply = message.reply, rootByMessage[message.id] == nil else { continue }
            let thread = reply.threadParentMessageID.flatMap { $0.isEmpty ? nil : $0 }
            let root = thread ?? rootByMessage[reply.parentMessageID] ?? reply.parentMessageID
            rootByMessage[message.id] = root
            replyCounts[root, default: 0] += 1
            order.append(message.id)
        }
        forgetOldest()
    }

    /// The thread a message is part of: its root for a reply, itself for a message that has replies.
    public func threadID(of messageID: String) -> String? {
        if let root = rootByMessage[messageID] { return root }
        return replyCounts[messageID] != nil ? messageID : nil
    }

    public func replyCount(of rootID: String) -> Int {
        replyCounts[rootID] ?? 0
    }

    private mutating func forgetOldest() {
        guard order.count > capacity else { return }
        let drop = order.count - capacity / 2
        for id in order.prefix(drop) {
            guard let root = rootByMessage.removeValue(forKey: id) else { continue }
            let left = (replyCounts[root] ?? 1) - 1
            replyCounts[root] = left > 0 ? left : nil
        }
        order.removeFirst(drop)
    }
}

extension ChatMessage {
    /// The message without the line naming what it answers, for a reply shown right under the message it answers.
    public func withoutReplyLine() -> ChatMessage {
        guard reply != nil else { return self }
        var copy = ChatMessage(
            id: id, channelID: channelID, timestamp: timestamp, author: author, fragments: fragments, badges: badges,
            messageType: messageType, isAction: isAction, bits: bits, reply: nil, notice: notice,
            sharedChatSource: sharedChatSource, moderation: moderation
        )
        copy.translation = translation
        return copy
    }
}
