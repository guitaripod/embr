import Foundation

/// Chat with everybody's name taken out, for a picture that goes further than the chat did. The same person stays the same
/// letter from line to line, so a conversation still reads as one, and the streamer keeps their name.
public nonisolated enum NamelessChat {
    /// - Parameter label: the words for a chatter known by a letter, "Chatter A".
    public static func hiding(_ messages: [ChatMessage], streamer: String, label: (String) -> String) -> [ChatMessage] {
        let names = Names(of: messages, streamer: streamer.lowercased(), label: label)
        return messages.map { message in
            var hidden = ChatMessage(
                id: message.id,
                channelID: message.channelID,
                timestamp: message.timestamp,
                author: names.author(message.author),
                fragments: message.fragments.map { names.fragment($0) },
                badges: message.badges,
                messageType: message.messageType,
                isAction: message.isAction,
                bits: message.bits,
                reply: message.reply.map { names.reply($0) },
                notice: message.notice.map { ChannelNotice(kind: $0.kind, systemMessage: names.text($0.systemMessage)) },
                sharedChatSource: message.sharedChatSource,
                moderation: message.moderation
            )
            hidden.translation = message.translation.map { names.text($0) }
            return hidden
        }
    }

    private struct Names {
        /// The words standing in for each login and each name it is shown under, lowercased.
        private var labels: [String: String] = [:]
        private var people = 0
        private let streamer: String

        init(of messages: [ChatMessage], streamer: String, label: (String) -> String) {
            self.streamer = streamer
            for message in messages {
                if let reply = message.reply { add(reply.parentLogin, reply.parentDisplayName, label) }
                add(message.author.login, message.author.displayName, label)
                for fragment in message.fragments {
                    switch fragment {
                    case .mention(let mention): add(mention.login, mention.displayName, label)
                    case .text(let text): text.matches(of: /@(\w{2,25})/).forEach { add(String($0.1), String($0.1), label) }
                    case .emote, .cheermote: break
                    }
                }
            }
        }

        private mutating func add(_ login: String, _ name: String, _ label: (String) -> String) {
            let login = login.lowercased()
            guard !login.isEmpty, login != streamer, labels[login] == nil else { return }
            let word = label(Self.letter(people))
            people += 1
            labels[login] = word
            labels[name.lowercased()] = word
        }

        private static func letter(_ index: Int) -> String {
            String(UnicodeScalar(UInt8(ascii: "A") + UInt8(index % 26)))
        }

        func author(_ user: ChatUser) -> ChatUser {
            guard let word = labels[user.login.lowercased()] else { return user }
            return ChatUser(id: "nameless-\(word)", login: "nameless", displayName: word, color: user.color)
        }

        func fragment(_ fragment: ChatFragment) -> ChatFragment {
            switch fragment {
            case .text(let value): .text(text(value))
            case .mention(let mention): .mention(MentionRef(userID: "", login: "nameless", displayName: labels[mention.login.lowercased()] ?? mention.displayName))
            case .emote, .cheermote: fragment
            }
        }

        func reply(_ reply: ReplyContext) -> ReplyContext {
            ReplyContext(
                parentMessageID: reply.parentMessageID, parentUserID: "", parentLogin: "nameless",
                parentDisplayName: labels[reply.parentLogin.lowercased()] ?? reply.parentDisplayName,
                parentText: text(reply.parentText), threadParentMessageID: reply.threadParentMessageID)
        }

        /// Every known name in the words, as a whole word. One of three letters or fewer goes only behind its @, since
        /// without it the word is more likely just a word.
        func text(_ value: String) -> String {
            value.replacing(/@?[\w]+/) { match in
                let word = String(match.0)
                let bare = word.hasPrefix("@") ? String(word.dropFirst()) : word
                guard bare.count > 3 || bare != word, let known = labels[bare.lowercased()] else { return word }
                return word.hasPrefix("@") ? "@\(known)" : known
            }
        }
    }
}
