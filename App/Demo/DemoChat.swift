#if DEBUG
import Foundation
import EmbrCore

/// Scripted chat for the invented channels: a believable crowd of fictional chatters, a few
/// replies, a gifted sub, a raid and an announcement, the same every launch.
enum DemoChat {
    struct Chatter {
        let login: String
        let name: String
        let color: String
        let badges: [String]
    }

    static let chatters: [Chatter] = [
        Chatter(login: "marnie_k", name: "Marnie_K", color: "#FF6B8B", badges: ["subscriber"]),
        Chatter(login: "tobias_ward", name: "tobias_ward", color: "#5AA9FF", badges: ["moderator"]),
        Chatter(login: "yuki_nine", name: "yuki_nine", color: "#7BDCB5", badges: ["subscriber", "vip"]),
        Chatter(login: "grumblebee", name: "GrumbleBee", color: "#FFC857", badges: []),
        Chatter(login: "lena_f", name: "Lena_F", color: "#B06BFF", badges: ["subscriber"]),
        Chatter(login: "capn_biscuit", name: "CapnBiscuit", color: "#FF8A3D", badges: ["vip"]),
        Chatter(login: "ravi_p", name: "ravi_p", color: "#2EE6D6", badges: []),
        Chatter(login: "olive_and_ink", name: "OliveAndInk", color: "#9ACD32", badges: ["subscriber"]),
        Chatter(login: "dmitri_o", name: "Dmitri_O", color: "#FF4D4D", badges: ["moderator", "subscriber"]),
        Chatter(login: "sunny_bay", name: "SunnyBay", color: "#FFD23F", badges: []),
        Chatter(login: "kwame_plays", name: "KwamePlays", color: "#4DA6FF", badges: ["subscriber"]),
        Chatter(login: "noodlecat77", name: "noodlecat77", color: "#FF7AC6", badges: []),
        Chatter(login: "hilda_b", name: "Hilda_B", color: "#6BD6FF", badges: ["subscriber"]),
        Chatter(login: "pepper_jack", name: "PepperJack", color: "#E8506F", badges: []),
        Chatter(login: "inari_s", name: "inari_s", color: "#A0E060", badges: ["vip"]),
        Chatter(login: "bluebell_x", name: "bluebell_x", color: "#8AB4FF", badges: ["subscriber"]),
        Chatter(login: "mattias_r", name: "mattias_r", color: "#FFB454", badges: []),
        Chatter(login: "zoe_quartz", name: "Zoe_Quartz", color: "#C792EA", badges: ["subscriber"]),
        Chatter(login: "fennel_fox", name: "fennel_fox", color: "#FF9E64", badges: []),
        Chatter(login: "ahmed_t", name: "Ahmed_T", color: "#7EE787", badges: ["subscriber"])
    ]

    static let general = [
        "hello everyone pogfox", "just got here, what did I miss?", "this is so good heartbeat", "clapfox clapfox clapfox",
        "lurking with tea cozycup", "first time catching you live!", "gg gg gg", "no way that just happened",
        "the music is perfect tonight", "o7", "chat is on fire today hypefox", "my cat is watching this with me",
        "can you zoom in a bit?", "love the new overlay", "been here since the first stream owlwave", "sadmoth that was so close",
        "popcornpanda", "ok that was clean", "what's the song?", "saving this clip for later",
        "hi from Lisbon!", "greetings from rainy Helsinki", "noodlelove noodlelove", "refreshing the page just to see more of this",
        "frogvibe frogvibe frogvibe", "catbop the beat in this one", "rocketgo LET'S GO", "bonk", "crowned king of the run",
        "thinkhard what if you go left", "dogwave hi chat", "teatime", "partyhat happy stream day!", "brainmelt",
        "sparkle so pretty sparkle", "zoomies", "pizzatime anyone else hungry?", "ghosty spooky hours",
        "qué buena jugada, no lo puedo creer", "das war wirklich unglaublich gut gespielt", "c'est incroyable, je regarde depuis Paris",
        "tämä on aivan mahtavaa katsottavaa tänään"
    ]

    private static let flavor: [String: [String]] = [
        "arena": ["that dodge was frame perfect", "the second boss pattern is brutal", "try the shield loadout next", "one more hit and it's over sadmoth", "the timing on that parry hypefox"],
        "space": ["don't forget fuel before the jump", "trade route to the outer ring looks profitable", "that freighter is overloaded lol", "the nebula looks incredible in this one"],
        "farm": ["the turnips are looking great", "rain means free watering cozycup", "put the beehives near the orchard", "south field is going to be gorgeous"],
        "road": ["brake earlier into that hairpin", "the grip on gravel is wild", "that was a perfect line", "slipstream him on the straight"],
        "dungeon": ["floor 40 is a trap room careful", "grab the key first!", "that slime is faster than it looks", "you have one potion left"],
        "studio": ["that loop is gorgeous", "can you add a bass line?", "key change at the bridge please", "this is going on my study playlist"],
        "board": ["Nf3 was better there", "he blundered the rook", "classic Sicilian ideas", "this endgame is so instructive"],
        "room": ["tell the story about the ferry again", "your setup looks so cozy", "how was your week?", "that's hilarious owlwave"],
        "kitchen": ["I can smell it from here", "low heat is the whole secret", "which rice is that?", "making this on Sunday", "what pan do you use?"],
        "canvas": ["the colour mixing is so smooth", "love the warm highlights", "what brush is that?", "the sky is stunning"],
        "peaks": ["the view from up there!", "wait is that a hidden path?", "build the bridge on the left side", "golden hour hits different"]
    ]

    private static func flavor(of channel: ChannelInfo) -> [String] {
        let game = DemoWorld.game(id: channel.gameID)
        return flavor[game?.name == "Kitchen Table" ? "kitchen" : flavorKey(game?.motif ?? .room)] ?? []
    }

    private static func flavorKey(_ motif: DemoMotif) -> String {
        switch motif {
        case .arena: return "arena"
        case .space: return "space"
        case .farm: return "farm"
        case .road: return "road"
        case .dungeon: return "dungeon"
        case .studio: return "studio"
        case .board: return "board"
        case .room: return "room"
        case .canvas: return "canvas"
        case .peaks: return "peaks"
        }
    }

    static func user(_ chatter: Chatter, index: Int) -> ChatUser {
        ChatUser(id: "8\(String(format: "%04d", index))", login: chatter.login, displayName: chatter.name, color: ChatColor(hex: chatter.color))
    }

    /// The lines that make the newest messages show off: the channel's own emotes and two mentions of the signed-in
    /// demo viewer, keyed by how far from the newest message they sit.
    private static func scriptedLine(at distance: Int, channel: ChannelInfo) -> String? {
        let own = DemoEmotes.channelNames(login: channel.broadcasterLogin)
        switch distance {
        case 2: return "\(own[0]) \(own[0]) \(own[0])"
        case 7: return "@\(DemoWorld.userLogin) welcome back! you missed the best part catbop"
        case 11: return "\(own[1]) this stream is so cozy \(own[4])"
        case 17: return "@\(DemoWorld.userLogin) the clip you asked for is up sparkle"
        case 24: return "frogvibe rocketgo crowned \(own[3])"
        default: return nil
        }
    }

    /// A moderator's view of the invented chat: two messages AutoMod holds, an unban request and a few log lines.
    static func moderation(channelID: String) -> [ModerationEvent] {
        let now = Date()
        let user = { (login: String, name: String) in ChatUser(id: "u-\(login)", login: login, displayName: name) }
        return [
            .action(ModerationLogEntry(action: "timeout", moderator: "tobias_ward", target: "spam_bot_42", reason: "Spam", seconds: 600, messageText: nil, at: now.addingTimeInterval(-300))),
            .action(ModerationLogEntry(action: "delete", moderator: "Dmitri_O", target: "loudmouth_9", reason: nil, seconds: nil, messageText: "buy followers at …", at: now.addingTimeInterval(-200))),
            .action(ModerationLogEntry(action: "slow", moderator: "tobias_ward", target: nil, reason: nil, seconds: 30, messageText: nil, at: now.addingTimeInterval(-120))),
            .held(HeldMessage(id: "held-1", author: user("grumpy_gus", "grumpy_gus"), text: "this streamer is so bad lmao", reason: "aggressive", heldAt: now.addingTimeInterval(-40))),
            .held(HeldMessage(id: "held-2", author: user("link_larry", "LinkLarry"), text: "free skins at sk1ns-giveaway dot com", reason: "blocked term", heldAt: now.addingTimeInterval(-10))),
            .unbanRequest(UnbanRequest(id: "req-1", user: user("sorry_sam", "SorrySam"), text: "I was out of line last week, sorry. Won't happen again.", createdAt: now.addingTimeInterval(-3600))),
        ]
    }

    private static let mentionLines = [
        "you're back! how was the trip?", "saved you a seat, the raid is about to land", "are you staying for the second half?",
        "the clip you asked for is up", "your shield loadout tip worked first try", "see you at the meetup on Saturday?",
    ]

    /// Two messages mentioning the signed-in demo viewer that arrive a moment after the chat opens, as a live chat's
    /// would, so Mentions and the unread counts have something to gather; history from before the chat opened never
    /// counts.
    static func arrivals(for channel: ChannelInfo, into continuation: AsyncStream<ChatEvent>.Continuation) -> Task<Void, Never> {
        Task {
            var random = DemoRandom(seed: "arrivals-" + channel.broadcasterLogin)
            let first = Int(random.next() % UInt64(mentionLines.count))
            let lines = [0, 3].map { step in
                (chatters[Int(random.next() % UInt64(chatters.count))], "@\(DemoWorld.userLogin) " + mentionLines[(first + step) % mentionLines.count])
            }
            for (offset, line) in lines.enumerated() {
                try? await Task.sleep(nanoseconds: UInt64(1_200_000_000 + offset * 900_000_000))
                guard !Task.isCancelled else { return }
                let position = chatters.firstIndex { $0.login == line.0.login } ?? 0
                continuation.yield(.message(ChatMessage(
                    id: "demo-arrival-\(channel.broadcasterLogin)-\(offset)",
                    channelID: channel.id,
                    timestamp: Date(),
                    author: user(line.0, index: position),
                    fragments: [.text(line.1)],
                    badges: DemoChatters.badges(of: line.0)
                )))
            }
            guard !Task.isCancelled else { return }
            if ProcessInfo.processInfo.environment["SHOT_LOOKTASTE"] != nil { continuation.yield(.message(ownLine(channel: channel))) }
            if let question = DemoSpeech.question(to: channel.broadcasterLogin) {
                let asker = ChatUser(id: DemoWorld.userID, login: DemoWorld.userLogin, displayName: DemoWorld.userLogin, color: ChatColor(hex: "#FF8A3D"))
                continuation.yield(.message(ownLine(channel: channel, id: "question", text: question.own, author: asker)))
                try? await Task.sleep(for: .seconds(0.6))
                continuation.yield(.message(ownLine(channel: channel, id: "question-other", text: question.other, author: user(chatters[2], index: 2))))
            }
        }
    }

    /// A line that just arrived from the signed-in demo viewer, or from another chatter: something to wear a look tried
    /// on in chat (`SHOT_LOOKTASTE`), or for the streamer to read aloud (`SHOT_ANSWERS`).
    private static func ownLine(
        channel: ChannelInfo, id: String = "own", text: String = "trying the new look, chat feels so cozy now catbop",
        author: ChatUser = ChatUser(id: DemoWorld.userID, login: DemoWorld.userLogin, displayName: DemoWorld.userLogin, color: ChatColor(hex: "#8E8E93"))
    ) -> ChatMessage {
        ChatMessage(
            id: "demo-\(id)-\(channel.broadcasterLogin)",
            channelID: channel.id,
            timestamp: Date(),
            author: author,
            fragments: [.text(text)],
            badges: []
        )
    }

    /// Messages per second asked for with `-screenshotChatRate`, read straight from the launch arguments since chat
    /// sources start off the main actor.
    static var liveRate: Int? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-screenshotChatRate"), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1])
    }

    /// A steady flow of new messages at the given rate, for measuring how chat holds up in a busy channel.
    static func live(for channel: ChannelInfo, perSecond rate: Int, into continuation: AsyncStream<ChatEvent>.Continuation) -> Task<Void, Never> {
        Task {
            var random = DemoRandom(seed: "live-" + channel.broadcasterLogin)
            let lines = flavor(of: channel) + general
            let perTick = max(1, rate / 20)
            var sequence = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                for _ in 0..<perTick {
                    let position = Int(random.next() % UInt64(chatters.count))
                    let chatter = chatters[position]
                    sequence += 1
                    continuation.yield(.message(ChatMessage(
                        id: "demo-live-\(channel.broadcasterLogin)-\(sequence)",
                        channelID: channel.id,
                        timestamp: Date(),
                        author: user(chatter, index: position),
                        fragments: [.text(lines[Int(random.next() % UInt64(lines.count))])],
                        badges: DemoChatters.badges(of: chatter)
                    )))
                }
            }
        }
    }

    static func messages(for channel: ChannelInfo, count: Int = 64) -> [ChatMessage] {
        var random = DemoRandom(seed: "chat-" + channel.broadcasterLogin)
        let lines = flavor(of: channel) + general
        let now = Date()
        var result: [ChatMessage] = []
        for index in 0..<count {
            let position = Int(random.next() % UInt64(chatters.count))
            let chatter = chatters[position]
            let line = lines[Int(random.next() % UInt64(lines.count))]
            let stamp = now.addingTimeInterval(-TimeInterval(count - index) * 4.5)
            let badges = DemoChatters.badges(of: chatter)
            var fragments = [ChatFragment.text(line)]
            var reply: ReplyContext?
            var notice: ChannelNotice?
            var type = MessageType.regular
            var isAction = false
            if index == count - 14, let parent = result.last {
                reply = ReplyContext(
                    parentMessageID: parent.id, parentUserID: parent.author.id, parentLogin: parent.author.login,
                    parentDisplayName: parent.author.displayName, parentText: parent.plainText
                )
                fragments = [.text("agreed, that was the best part")]
            }
            if index == count - 9 {
                notice = ChannelNotice(kind: .resub, systemMessage: "\(chatter.name) subscribed with Prime. They've subscribed for 14 months!")
                fragments = [.text("14 months and still here heartbeat")]
            }
            if index == count - 20 {
                notice = ChannelNotice(kind: .raid, systemMessage: "18 raiders from SunnyBay have joined!")
                fragments = []
            }
            if index == count - 5 {
                isAction = true
                fragments = [.text("slides into chat with snacks")]
            }
            if index == count - 3 {
                type = .channelPointsHighlighted
                fragments = [.text("Highlighted: hydrate, you legend cozycup")]
            }
            if let text = scriptedLine(at: count - index, channel: channel) {
                fragments = [.text(text)]
            }
            if let line = DemoThread.line(at: count - index, on: channel.broadcasterLogin, earlier: result, count: count) {
                fragments = [.text(line.text)]
                reply = line.reply
            }
            result.append(ChatMessage(
                id: "demo-\(channel.broadcasterLogin)-\(index)",
                channelID: channel.id,
                timestamp: stamp,
                author: user(chatter, index: position),
                fragments: fragments,
                badges: badges,
                messageType: type,
                isAction: isAction,
                reply: reply,
                notice: notice
            ))
        }
        return result
    }
}

/// The chat connection for an invented channel: connects at once and replays the scripted history.
final class DemoChatSource: ChatSource {
    private let channel: ChannelInfo

    private let moderates: Bool

    init(channel: ChannelInfo, moderates: Bool = false) {
        self.channel = channel
        self.moderates = moderates
    }

    func start() -> AsyncStream<ChatEvent> {
        let channel = self.channel
        return AsyncStream { continuation in
            continuation.yield(.connection(.connected))
            continuation.yield(.roomState(RoomState()))
            for message in DemoChat.messages(for: channel) {
                continuation.yield(.message(message))
            }
            if moderates {
                for event in DemoChat.moderation(channelID: channel.id) {
                    continuation.yield(.moderation(event))
                }
            }
            let arrivals = DemoChat.arrivals(for: channel, into: continuation)
            let replies = DemoThread.arrivals(for: channel, into: continuation)
            let flow = DemoChat.liveRate.flatMap { $0 > 0 ? DemoChat.live(for: channel, perSecond: $0, into: continuation) : nil }
            continuation.onTermination = { _ in
                arrivals.cancel()
                replies.cancel()
                flow?.cancel()
            }
        }
    }

    func stop() async {}

    func send(_ text: String, replyParentID: String?) async throws -> SendResult {
        SendResult(messageID: "demo-sent", isSent: true)
    }
}
#endif
