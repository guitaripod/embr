import Foundation
import Testing
@testable import EmbrCore

@Suite("Who is in chat")
struct ChatRosterTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func message(
        _ login: String,
        id: String? = nil,
        at seconds: TimeInterval,
        badges: [MessageBadge] = [],
        text: String = "hi",
        fragments: [ChatFragment]? = nil,
        type: MessageType = .regular,
        notice: Bool = false,
        reply: ReplyContext? = nil
    ) -> ChatMessage {
        ChatMessage(
            id: UUID().uuidString,
            channelID: "c",
            timestamp: start.addingTimeInterval(seconds),
            author: ChatUser(id: id ?? "id-\(login)", login: login, displayName: login.capitalized),
            fragments: fragments ?? [.text(text)],
            badges: badges,
            messageType: type,
            reply: reply,
            notice: notice ? ChannelNotice(kind: .sub, systemMessage: "subscribed") : nil
        )
    }

    @Test func groupsByRoleInListOrderAndMostRecentFirst() {
        var roster = ChatRoster()
        roster.record([
            Self.message("alice", at: 1),
            Self.message("nightbot", at: 2, badges: [MessageBadge(setID: "moderator", id: "1")]),
            Self.message("streamer", at: 3, badges: [MessageBadge(setID: "broadcaster", id: "1")]),
            Self.message("bob", at: 4, badges: [MessageBadge(setID: "subscriber", id: "12", info: "14")]),
            Self.message("modmo", at: 5, badges: [MessageBadge(setID: "moderator", id: "1"), MessageBadge(setID: "subscriber", id: "0")]),
            Self.message("carol", at: 6),
            Self.message("vivi", at: 7, badges: [MessageBadge(setID: "vip", id: "1")]),
        ])
        let sections = roster.sections()
        #expect(sections.map(\.role) == [.broadcaster, .moderator, .vip, .subscriber, .viewer, .bot])
        #expect(sections.first { $0.role == .viewer }?.chatters.map(\.user.login) == ["carol", "alice"])
        #expect(roster.chatter(for: ChatUser(id: "id-bob", login: "bob", displayName: "Bob"))?.subscriberMonths == 14)
    }

    @Test func keepsWhatTheyLastSaidAndTheBitsTheyCheered() {
        var roster = ChatRoster()
        let late = Self.message("alice", at: 9, text: "second\nline")
        roster.record([
            Self.message("alice", at: 5, text: "first"),
            late,
            Self.message("alice", at: 7, text: "arrived late"),
            Self.message("alice", at: 10, notice: true),
            Self.message("bob", at: 1, text: String(repeating: "a", count: 400)),
        ])
        var cheer = Self.message("alice", at: 11, text: "Cheer100 nice")
        cheer = ChatMessage(id: cheer.id, channelID: "c", timestamp: cheer.timestamp, author: cheer.author, fragments: cheer.fragments, bits: 100)
        roster.record([cheer, ChatMessage(id: "x", channelID: "c", timestamp: cheer.timestamp, author: cheer.author, fragments: [.text("Cheer50")], bits: 50)])
        let alice = roster.chatter(for: late.author)
        #expect(alice?.lastMessage == "Cheer50")
        #expect(alice?.bits == 150)
        #expect(roster.chatter(for: ChatUser(id: "id-bob", login: "bob", displayName: "Bob"))?.lastMessage?.count == Chatter.lastMessageLimit)
        var quiet = ChatRoster()
        quiet.record([Self.message("carol", at: 1, text: "one\ntwo"), Self.message("carol", at: 2, notice: true)])
        #expect(quiet.chatter(for: ChatUser(id: "id-carol", login: "carol", displayName: "Carol"))?.lastMessage == "one two")
    }

    @Test func countsSpokenMessagesAndKeepsTheLatestLook() {
        var roster = ChatRoster()
        roster.record([
            Self.message("dee", at: 10),
            Self.message("dee", at: 20, badges: [MessageBadge(setID: "subscriber", id: "0", info: "1")], notice: true),
            Self.message("dee", at: 5, type: .userIntro),
        ])
        let dee = roster.chatter(for: ChatUser(id: "id-dee", login: "dee", displayName: "Dee"))
        #expect(dee?.messageCount == 2)
        #expect(dee?.firstSeen == Self.start.addingTimeInterval(5))
        #expect(dee?.lastSeen == Self.start.addingTimeInterval(20))
        #expect(dee?.role == .subscriber)
        #expect(dee?.isFirstTimeChatter == true)
    }

    @Test func searchMatchesLoginOrDisplayNameAndIgnoresTheAtSign() {
        var roster = ChatRoster()
        roster.record([Self.message("lumenfox", at: 1), Self.message("other", at: 2)])
        #expect(roster.sections(matching: "@LUMEN").flatMap(\.chatters).map(\.user.login) == ["lumenfox"])
        #expect(roster.sections(matching: "zzz").isEmpty)
        #expect(roster.sections(activeSince: Self.start.addingTimeInterval(2)).flatMap(\.chatters).map(\.user.login) == ["other"])
    }

    @Test func chattersWithoutAnIdAreKeptByLogin() {
        var roster = ChatRoster()
        roster.record([Self.message("Anon", id: "", at: 1), Self.message("anon", id: "", at: 2)])
        #expect(roster.count == 1)
        #expect(roster.sections().first?.chatters.first?.messageCount == 2)
    }

    /// Any stream of messages leaves the roster within its capacity, keeps the most recently seen people, sorts each
    /// section newest first and never counts a chatter twice.
    @Test(arguments: 0..<40)
    func holdsItsInvariantsOnRandomChat(seed: Int) {
        var generator = SeededGenerator(seed: UInt64(seed + 1))
        let capacity = Int.random(in: 1...30, using: &generator)
        var roster = ChatRoster(capacity: capacity)
        var lastSeen: [String: TimeInterval] = [:]
        var clock: TimeInterval = 0
        for _ in 0..<Int.random(in: 1...12, using: &generator) {
            var batch: [ChatMessage] = []
            for _ in 0..<Int.random(in: 1...40, using: &generator) {
                clock += 1
                let login = "user\(Int.random(in: 0..<50, using: &generator))"
                let roles = ["broadcaster", "moderator", "vip", "subscriber", "staff", "turbo"]
                let badges = Bool.random(using: &generator) ? [MessageBadge(setID: roles.randomElement(using: &generator)!, id: "1")] : []
                batch.append(Self.message(login, at: clock, badges: badges))
                lastSeen[login] = clock
            }
            roster.record(batch)
        }
        let everyone = roster.sections().flatMap(\.chatters)
        #expect(roster.count <= capacity)
        #expect(everyone.count == roster.count)
        #expect(Set(everyone.map(\.id)).count == everyone.count)
        let kept = Set(everyone.map(\.user.login))
        let newest = Set(lastSeen.sorted { $0.value > $1.value }.prefix(capacity).map(\.key))
        #expect(kept == newest)
        for section in roster.sections() {
            #expect(section.chatters.map(\.lastSeen) == section.chatters.map(\.lastSeen).sorted(by: >))
        }
    }

    @Test func topTalkersRankByMessagesLeavingOutBotsAndNotices() {
        var roster = ChatRoster()
        roster.record([
            Self.message("early", at: 1),
            Self.message("nightbot", at: 2), Self.message("nightbot", at: 3), Self.message("nightbot", at: 4),
            Self.message("loud", at: 5), Self.message("loud", at: 6), Self.message("loud", at: 7),
            Self.message("late", at: 8),
            Self.message("gifter", at: 9, notice: true), Self.message("gifter", at: 10, notice: true),
            Self.message("middle", at: 11), Self.message("middle", at: 12),
        ])
        #expect(roster.topTalkers(3).map(\.user.login) == ["loud", "middle", "early"])
        #expect(roster.topTalkers(0).isEmpty)
    }

    /// The single pass gives exactly what sorting everyone would.
    @Test(arguments: 0..<40)
    func topTalkersMatchAFullSort(seed: Int) {
        var generator = SeededGenerator(seed: UInt64(seed + 100))
        var roster = ChatRoster()
        var clock: TimeInterval = 0
        for _ in 0..<Int.random(in: 0...300, using: &generator) {
            clock += Double(Int.random(in: 0...1, using: &generator))
            roster.record([Self.message("user\(Int.random(in: 0..<40, using: &generator))", at: clock)])
        }
        let limit = Int.random(in: 1...6, using: &generator)
        let sorted = roster.sections().flatMap(\.chatters).sorted {
            if $0.messageCount != $1.messageCount { return $0.messageCount > $1.messageCount }
            if $0.firstSeen != $1.firstSeen { return $0.firstSeen < $1.firstSeen }
            return $0.user.login < $1.user.login
        }
        #expect(roster.topTalkers(limit).map(\.id) == sorted.prefix(limit).map(\.id))
    }
}

@Suite("Chatter insight")
struct ChatterInsightTests {
    private static let day: TimeInterval = 86_400

    private static func said(_ fragments: [ChatFragment], at seconds: TimeInterval, reply: ReplyContext? = nil) -> ChatMessage {
        ChatMessage(
            id: UUID().uuidString,
            channelID: "c",
            timestamp: Date(timeIntervalSince1970: 1_800_000_000 + seconds),
            author: ChatUser(id: "1", login: "fan", displayName: "Fan"),
            fragments: fragments,
            reply: reply
        )
    }

    @Test func ranksEmotesOncePerMessageAndCountsDays() {
        let kappa = TwitchEmoteRef(id: "25", text: "Kappa")
        let messages = [
            Self.said([.text("OMEGALUL OMEGALUL OMEGALUL "), .emote(kappa)], at: 0),
            Self.said([.text("OMEGALUL nice")], at: 60),
            Self.said([.emote(kappa), .text(" catJAM")], at: Self.day * 2),
        ]
        let insight = ChatterInsight(messages: messages, emoteNames: ["OMEGALUL", "catJAM"], calendar: Self.utc)
        #expect(insight.messageCount == 3)
        #expect(insight.activeDays == 2)
        #expect(insight.topEmotes.map(\.name) == ["OMEGALUL", "Kappa", "catJAM"])
        #expect(insight.topEmotes.map(\.count) == [2, 2, 1])
        #expect(insight.topEmotes[1].twitchEmote == kappa)
    }

    @Test func partnersComeFromRepliesThenMentions() {
        let reply = ReplyContext(parentMessageID: "p", parentUserID: "2", parentLogin: "Lumenfox", parentDisplayName: "LumenFox", parentText: "hey")
        let messages = [
            Self.said([.text("@lumenfox same")], at: 0, reply: reply),
            Self.said([.text("hi @LumenFox, @bob! and @fan")], at: 1),
            Self.said([.mention(MentionRef(userID: "3", login: "bob", displayName: "Bob")), .text(" gg")], at: 2),
        ]
        let insight = ChatterInsight(messages: messages)
        #expect(insight.partners.map(\.login) == ["lumenfox", "bob"])
        #expect(insight.partners.map(\.count) == [2, 2])
        #expect(insight.partners.first?.displayName == "LumenFox")
    }

    @Test func noticesAreNotMessages() {
        let notice = ChatMessage(
            id: "n", channelID: "c", timestamp: Date(), author: ChatUser(id: "1", login: "fan", displayName: "Fan"),
            fragments: [], notice: ChannelNotice(kind: .sub, systemMessage: "subscribed")
        )
        #expect(ChatterInsight(messages: [notice]) == .empty)
    }

    private static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
}

@Suite("Chatter lookups")
struct ChatterLookupTests {
    @Test func buildsOnlyLoginShapedURLs() {
        #expect(ChatterLookup.tenureURL(user: "Fan_1", channel: "lumenfox")?.absoluteString == "https://api.ivr.fi/v2/twitch/subage/fan_1/lumenfox")
        #expect(ChatterLookup.tenureURL(user: "../x", channel: "lumenfox") == nil)
        #expect(ChatterLookup.logURL(user: "fan", channel: "a b", month: ChatLogMonth(year: 2026, month: 11)) == nil)
        #expect(ChatterLookup.logURL(user: "fan", channel: "lumenfox", month: ChatLogMonth(year: 2026, month: 11))?.absoluteString
            == "https://logs.ivr.fi/channel/lumenfox/user/fan/2026/11?json=1")
        #expect(ChatterLookup.logMonthsURL(user: "fan", channel: "lumenfox")?.absoluteString == "https://logs.ivr.fi/list?channel=lumenfox&user=fan")
        #expect(ChatterLookup.channelURL(channel: "lumenfox")?.absoluteString == "https://api.ivr.fi/v2/twitch/user?login=lumenfox")
        #expect(ChatterLookup.login("ünïcode") == nil)
    }

    @Test func readsAPaidSubscriberWithAFollow() throws {
        let json = """
        {"user":{"id":"1","login":"fan","displayName":"Fan"},"channel":{"id":"2","login":"lumenfox","displayName":"LumenFox"},
         "statusHidden":false,"followedAt":"2021-03-04T05:06:07Z",
         "streak":{"elapsedDays":10,"daysRemaining":21,"months":7,"end":"2027-01-08T00:00:00Z","start":"2026-12-08T00:00:00Z"},
         "cumulative":{"elapsedDays":10,"daysRemaining":21,"months":14,"end":"2027-01-08T00:00:00Z","start":"2026-12-08T00:00:00Z"},
         "meta":{"type":"paid","tier":"1","endsAt":null,"renewsAt":"2027-01-08T00:00:00Z","giftMeta":null}}
        """
        let tenure = try #require(ChatterLookup.tenure(fromJSON: Data(json.utf8)))
        #expect(tenure.followedAt == ISO8601DateFormatter().date(from: "2021-03-04T05:06:07Z"))
        #expect(tenure.subscribedMonths == 14)
        #expect(tenure.streakMonths == 7)
        #expect(tenure.tier == "1")
        #expect(!tenure.isGift)
        #expect(!tenure.isHidden)
    }

    @Test func readsAFormerSubscriberWithAFractionalFollow() throws {
        let json = """
        {"statusHidden":false,"followedAt":"2019-01-02T03:04:05.678Z","streak":null,
         "cumulative":{"months":3,"end":"2024-01-01T00:00:00Z","start":"2023-12-01T00:00:00Z"},"meta":null}
        """
        let tenure = try #require(ChatterLookup.tenure(fromJSON: Data(json.utf8)))
        #expect(tenure.followedAt != nil)
        #expect(tenure.subscribedMonths == 3)
        #expect(tenure.streakMonths == nil)
        #expect(tenure.tier == nil)
    }

    @Test func readsANeverFollowedViewer() throws {
        let json = #"{"statusHidden":true,"followedAt":null,"streak":null,"cumulative":null,"meta":null}"#
        let tenure = try #require(ChatterLookup.tenure(fromJSON: Data(json.utf8)))
        #expect(tenure.followedAt == nil)
        #expect(tenure.subscribedMonths == nil)
        #expect(tenure.isHidden)
        #expect(ChatterLookup.tenure(fromJSON: Data("Not found".utf8)) == nil)
    }

    @Test func readsTheChatterCount() {
        #expect(ChatterLookup.chatterCount(fromJSON: Data(#"[{"login":"lumenfox","chatterCount":1059}]"#.utf8)) == 1059)
        #expect(ChatterLookup.chatterCount(fromJSON: Data("[]".utf8)) == nil)
    }

    @Test func listsLoggedMonthsNewestFirst() {
        let json = #"{"availableLogs":[{"year":"2025","month":"12"},{"year":"2026","month":"2"},{"year":"2026","month":"13"},{"year":"2026","month":"11"}]}"#
        #expect(ChatterLookup.logMonths(fromJSON: Data(json.utf8)) == [
            ChatLogMonth(year: 2026, month: 11), ChatLogMonth(year: 2026, month: 2), ChatLogMonth(year: 2025, month: 12),
        ])
        #expect(ChatterLookup.logMonths(fromJSON: Data("Not found".utf8)).isEmpty)
    }

    @Test func readsLoggedLinesAsChatMessagesOldestFirst() {
        let newer = "@tmi-sent-ts=1794769907930;id=b;room-id=2;user-id=1;display-name=Fan;badges=subscriber/12;badge-info=subscriber/14;color=#FF0000;emotes=25:0-4 :fan!fan@fan.tmi.twitch.tv PRIVMSG #lumenfox :Kappa later"
        let older = "@tmi-sent-ts=1794769800000;id=a;room-id=2;user-id=1;display-name=Fan;badges=;emotes= :fan!fan@fan.tmi.twitch.tv PRIVMSG #lumenfox :first"
        let payload: [String: Any] = ["messages": [["text": "Kappa later", "raw": newer], ["text": "first", "raw": older], ["text": "no raw"]]]
        let data = try! JSONSerialization.data(withJSONObject: payload)
        let messages = ChatterLookup.logMessages(fromJSON: data, channelID: "2")
        #expect(messages.map(\.id) == ["a", "b"])
        #expect(messages.last?.badges.first?.info == "14")
        #expect(messages.last?.fragments.first == .emote(TwitchEmoteRef(id: "25", text: "Kappa")))
    }
}

/// A small deterministic generator, so a failing random case can be run again.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
