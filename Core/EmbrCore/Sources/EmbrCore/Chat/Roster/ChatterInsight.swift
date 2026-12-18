import Foundation

/// What one chatter's messages say about them in a channel: how much they talk, over how many days, the emotes they
/// reach for and who they talk to. It is worked out on the device from the messages the card already holds and kept
/// nowhere.
public struct ChatterInsight: Sendable, Equatable {
    public struct EmoteUse: Sendable, Equatable, Hashable {
        public let name: String
        public let twitchEmote: TwitchEmoteRef?
        public let count: Int
    }

    public struct Partner: Sendable, Equatable, Hashable {
        public let login: String
        public let displayName: String
        public let count: Int
    }

    public let messageCount: Int
    public let first: Date?
    public let last: Date?
    /// Calendar days with at least one message, which stands in for streams they chatted in.
    public let activeDays: Int
    public let topEmotes: [EmoteUse]
    public let partners: [Partner]

    public static let empty = ChatterInsight(messageCount: 0, first: nil, last: nil, activeDays: 0, topEmotes: [], partners: [])

    public init(messageCount: Int, first: Date?, last: Date?, activeDays: Int, topEmotes: [EmoteUse], partners: [Partner]) {
        self.messageCount = messageCount
        self.first = first
        self.last = last
        self.activeDays = activeDays
        self.topEmotes = topEmotes
        self.partners = partners
    }

    /// Reads a chatter's messages. `emoteNames` are the third-party emotes the chat knows (7TV, BetterTTV,
    /// FrankerFaceZ), which arrive as plain words; Twitch's own arrive as emote fragments.
    public init(
        messages: [ChatMessage],
        emoteNames: Set<String> = [],
        calendar: Calendar = .current,
        emoteLimit: Int = 6,
        partnerLimit: Int = 3
    ) {
        let spoken = messages.filter { $0.notice == nil }
        messageCount = spoken.count
        first = spoken.map(\.timestamp).min()
        last = spoken.map(\.timestamp).max()
        activeDays = Set(spoken.map { calendar.startOfDay(for: $0.timestamp) }).count

        var emoteCounts: [String: (ref: TwitchEmoteRef?, count: Int, order: Int)] = [:]
        var partnerCounts: [String: (name: String, count: Int, order: Int)] = [:]
        var order = 0
        for message in spoken {
            for name in Self.emotes(in: message, emoteNames: emoteNames) {
                order += 1
                let entry = emoteCounts[name.name] ?? (name.ref, 0, order)
                emoteCounts[name.name] = (entry.ref ?? name.ref, entry.count + 1, entry.order)
            }
            for partner in Self.addressees(of: message) where partner.login != message.author.login.lowercased() {
                order += 1
                let entry = partnerCounts[partner.login] ?? (partner.displayName, 0, order)
                partnerCounts[partner.login] = (entry.name, entry.count + 1, entry.order)
            }
        }
        topEmotes = Self.ranked(emoteCounts, count: \.count, order: \.order)
            .prefix(emoteLimit)
            .map { EmoteUse(name: $0.key, twitchEmote: $0.value.ref, count: $0.value.count) }
        partners = Self.ranked(partnerCounts, count: \.count, order: \.order)
            .prefix(partnerLimit)
            .map { Partner(login: $0.key, displayName: $0.value.name, count: $0.value.count) }
    }

    /// Most used first; a tie goes to the one used first.
    private static func ranked<Value>(
        _ counts: [String: Value],
        count: (Value) -> Int,
        order: (Value) -> Int
    ) -> [(key: String, value: Value)] {
        counts.sorted { lhs, rhs in
            let left = count(lhs.value)
            let right = count(rhs.value)
            return left != right ? left > right : order(lhs.value) < order(rhs.value)
        }
    }

    /// Each emote in a message once, however often it repeats there, so one wall of the same emote counts as one use.
    private static func emotes(in message: ChatMessage, emoteNames: Set<String>) -> [(name: String, ref: TwitchEmoteRef?)] {
        var seen = Set<String>()
        var found: [(name: String, ref: TwitchEmoteRef?)] = []
        for fragment in message.fragments {
            switch fragment {
            case .emote(let emote):
                if seen.insert(emote.text).inserted { found.append((emote.text, emote)) }
            case .text(let text):
                for word in text.split(whereSeparator: \.isWhitespace) {
                    let name = String(word)
                    if emoteNames.contains(name), seen.insert(name).inserted { found.append((name, nil)) }
                }
            default:
                break
            }
        }
        return found
    }

    /// The people a message is addressed to: the author of the message it replies to, or else whoever it mentions.
    private static func addressees(of message: ChatMessage) -> [(login: String, displayName: String)] {
        if let reply = message.reply, !reply.parentLogin.isEmpty {
            return [(reply.parentLogin.lowercased(), reply.parentDisplayName.isEmpty ? reply.parentLogin : reply.parentDisplayName)]
        }
        var seen = Set<String>()
        var found: [(login: String, displayName: String)] = []
        for fragment in message.fragments {
            switch fragment {
            case .mention(let mention):
                let login = mention.login.lowercased()
                if !login.isEmpty, seen.insert(login).inserted { found.append((login, mention.displayName)) }
            case .text(let text):
                for word in text.split(whereSeparator: \.isWhitespace) where word.hasPrefix("@") && word.count > 1 {
                    let name = word.dropFirst().trimmingCharacters(in: CharacterSet(charactersIn: ",.:;!?"))
                    let login = name.lowercased()
                    guard Self.isLogin(login), seen.insert(login).inserted else { continue }
                    found.append((login, name))
                }
            default:
                break
            }
        }
        return found
    }

    static func isLogin(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 25 && value.unicodeScalars.allSatisfy { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "_" }
    }
}
