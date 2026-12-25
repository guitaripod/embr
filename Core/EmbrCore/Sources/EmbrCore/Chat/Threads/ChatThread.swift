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

    /// The replies as a thread shows them. Twitch puts the name of whoever is answered in front of every reply, which
    /// says nothing under the message it answers, so it goes; a reply to another reply keeps the line quoting that one.
    public var shownReplies: [ChatMessage] {
        let byID = Dictionary(replies.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return replies.map { message in
            guard let reply = message.reply else { return message }
            let words = message.withoutAddress(to: reply)
            guard reply.parentMessageID != rootID else { return words.withoutReplyLine() }
            let quote = byID[reply.parentMessageID].map { parent in
                parent.reply.map { parent.withoutAddress(to: $0).plainText } ?? parent.plainText
            } ?? ChatMessage.withoutLeadingName(reply.parentText)
            return words.replacing(reply: ReplyContext(
                parentMessageID: reply.parentMessageID, parentUserID: reply.parentUserID, parentLogin: reply.parentLogin,
                parentDisplayName: reply.parentDisplayName, parentText: quote, threadParentMessageID: reply.threadParentMessageID
            ))
        }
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
        reply == nil ? self : replacing(reply: nil)
    }

    /// The message without the name of the person it answers in front, however often it stands there. A message that
    /// is nothing but the name keeps it, and so does one that names somebody else.
    func withoutAddress(to reply: ReplyContext) -> ChatMessage {
        var rest = fragments[...]
        var removed = false
        while let first = rest.first {
            switch first {
            case .mention(let ref) where Self.isSame(ref, as: reply):
                rest.removeFirst()
                removed = true
                continue
            case .text(let value):
                let words = value.drop(while: \.isWhitespace)
                if words.isEmpty {
                    rest.removeFirst()
                    continue
                }
                if let after = Self.dropName(from: words, of: reply) {
                    rest[rest.startIndex] = .text(String(after))
                    removed = true
                    continue
                }
                if removed { rest[rest.startIndex] = .text(String(words)) }
            default:
                break
            }
            break
        }
        return removed && !rest.isEmpty ? replacing(fragments: Array(rest), reply: reply) : self
    }

    /// A quote without the name it begins with, for one whose own message has left the chat.
    static func withoutLeadingName(_ text: String) -> String {
        guard text.hasPrefix("@"), let end = text.firstIndex(where: \.isWhitespace) else { return text }
        let rest = text[end...].drop(while: \.isWhitespace)
        return rest.isEmpty ? text : String(rest)
    }

    func replacing(reply: ReplyContext?) -> ChatMessage {
        replacing(fragments: fragments, reply: reply)
    }

    private func replacing(fragments: [ChatFragment], reply: ReplyContext?) -> ChatMessage {
        var copy = ChatMessage(
            id: id, channelID: channelID, timestamp: timestamp, author: author, fragments: fragments, badges: badges,
            messageType: messageType, isAction: isAction, bits: bits, reply: reply, notice: notice,
            sharedChatSource: sharedChatSource, moderation: moderation
        )
        copy.translation = translation
        copy.readAloud = readAloud
        return copy
    }

    private static func isSame(_ ref: MentionRef, as reply: ReplyContext) -> Bool {
        (!ref.userID.isEmpty && ref.userID == reply.parentUserID) || names(ref.login, reply) || names(ref.displayName, reply)
    }

    private static func dropName(from words: Substring, of reply: ReplyContext) -> Substring? {
        guard words.first == "@" else { return nil }
        let end = words.firstIndex(where: \.isWhitespace) ?? words.endIndex
        guard names(String(words[..<end].dropFirst()), reply) else { return nil }
        return words[end...]
    }

    private static func names(_ name: String, _ reply: ReplyContext) -> Bool {
        let name = name.lowercased()
        return !name.isEmpty && (name == reply.parentLogin.lowercased() || name == reply.parentDisplayName.lowercased())
    }
}
