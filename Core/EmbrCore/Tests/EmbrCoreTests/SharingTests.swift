import Foundation
import Testing
@testable import EmbrCore

@Suite struct SharedLinkTests {
    static let slug = "BraveEmberFoxKappa-a1B2c3D4e5F6g7H8"

    static let addresses: [(String, SharedLink)] = [
        ("https://www.twitch.tv/LumenFox", .channel("lumenfox")),
        ("@LumenFox", .channel("lumenfox")),
        ("  lumenfox\n", .channel("lumenfox")),
        ("twitch.tv/lumenfox?tt_medium=share", .channel("lumenfox")),
        ("https://www.twitch.tv/lumenfox/videos?filter=archives", .channel("lumenfox")),
        ("https://www.twitch.tv/lumenfox/clip/\(slug)?filter=clips", .clip(slug: slug, login: "lumenfox")),
        ("https://clips.twitch.tv/\(slug)", .clip(slug: slug, login: nil)),
        ("https://clips.twitch.tv/embed?clip=\(slug)", .clip(slug: slug, login: nil)),
        ("https://www.twitch.tv/videos/123456789?t=1h2m3s", .video(id: "123456789", at: 3723)),
        ("https://m.twitch.tv/videos/123456789", .video(id: "123456789", at: nil)),
        ("https://player.twitch.tv/?video=v123456789&t=90s", .video(id: "123456789", at: 90)),
        ("https://www.twitch.tv/directory/category/just-chatting", .category("just-chatting")),
        ("https://www.twitch.tv/directory/game/Baldur's%20Gate%203", .category("baldurs-gate-3")),
        ("https://www.twitch.tv/directory/game/Pok%C3%A9mon%20GO", .category("pokemon-go")),
        ("https://www.twitch.tv/directory/game/Puzzle%20%26%20Dragons", .category("puzzle-and-dragons")),
        ("https://embr.midgarcorp.cc/lineup/lumenfox+Zoe_Quartz+lumenfox", .lineup(["lumenfox", "zoe_quartz"])),
        ("https://embr.midgarcorp.cc/lumenfox/clip/\(slug)?c=Mika:KEKW", .clip(slug: slug, login: "lumenfox")),
    ]

    @Test(arguments: addresses) func readsWhatPeoplePaste(typed: String, link: SharedLink) {
        #expect(SharedLink(typed: typed) == link)
    }

    @Test(arguments: addresses.map(\.1)) func readsBackEveryAddressItWrites(link: SharedLink) throws {
        #expect(SharedLink(link.url()) == link)
        let inApp = try #require(link.appURL.flatMap { SharedLink($0) })
        if case .clip(let slug, _) = link {
            #expect(inApp == .clip(slug: slug, login: nil))
        } else {
            #expect(inApp == link)
        }
        if let twitch = link.twitchURL { #expect(SharedLink(twitch) == link) }
    }

    @Test(arguments: [
        "", "hello there", "https://example.com/lumenfox", "https://www.twitch.tv/", "twitch.tv/directory", "twitch.tv/settings/profile",
        "https://www.twitch.tv/videos/12", "embr.midgarcorp.cc/lineup/!!", "https://nottwitch.tv/lumenfox", "https://twitch.tv.example.com/lumenfox",
    ]) func leavesEverythingElseAlone(typed: String) {
        #expect(SharedLink(typed: typed) == nil)
    }

    @Test func theAppsOwnRoomsAreNotSharedPages() throws {
        for room in ["favorites", "library", "studio"] {
            #expect(SharedLink(try #require(URL(string: "embr://\(room)"))) == nil)
        }
    }

    @Test func aCategoryIsSharedByTheWordTwitchGivesIt() throws {
        let answer = Data(#"{"data":{"game":{"id":"515025","name":"Overwatch","slug":"overwatch-2"}}}"#.utf8)
        let game = try #require(try TwitchDetailGQL.decodeGame(answer))
        let request = TwitchDetailGQL.categoryRequest(slug: game.slug)

        #expect(SharedLink.category(game.slug).url().absoluteString == "https://embr.midgarcorp.cc/directory/category/overwatch-2")
        #expect(String(decoding: try #require(request.body), as: UTF8.self).contains(#""slug":"overwatch-2""#))
    }

    @Test func aMomentReadsAsTwitchWritesIt() {
        #expect(SharedLink.clock(10_526) == "2h55m26s")
        #expect(SharedLink.clock(3600) == "1h0m0s")
        #expect(SharedLink.clock(200) == "3m20s")
        #expect(SharedLink.clock(5) == "5s")
        #expect(SharedLink.seconds("175m") == 10_500)
        #expect(SharedLink.seconds("90") == 90)
        #expect(SharedLink.seconds("") == nil)
        #expect(SharedLink.seconds("soon") == nil)
        #expect(SharedLink.video(id: "123456789", at: 0).path == "/videos/123456789")
    }

    @Test func aLineupHoldsTwelve() {
        #expect(SharedLink.lineup(of: (0..<20).map { "fox\($0)" }) == .lineup((0..<12).map { "fox\($0)" }))
        #expect(SharedLink.lineup(of: ["!!"]) == nil)
        #expect(SharedLink.lineup(["lumenfox", "zoe"]).url(from: "Marcus").absoluteString == "https://embr.midgarcorp.cc/lineup/lumenfox+zoe?by=Marcus")
    }

    @Test func theChatTravelsInTheAddress() throws {
        let lines = [SharedLine(name: "Mika", text: "KEKW 100% + more"), SharedLine(name: nil, text: "é 🔥")].compactMap { $0 }
        let url = SharedLink.video(id: "123456789", at: 90).url(lines: lines)
        let items = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)

        #expect(items.map(\.name) == ["t", "c", "c"])
        #expect(items.compactMap(\.value) == ["1m30s", "Mika:KEKW 100% + more", ":é 🔥"])
        #expect(!url.absoluteString.contains("+"))
        #expect(SharedLine.lines(in: url) == lines)
    }
}

@Suite struct SharedLineTests {
    @Test func keepsWordsAndEmotes() throws {
        let line = try #require(SharedLine(name: " Zoe_Quartz ", text: "  catJAM\n catJAM  "))
        #expect(line.name == "Zoe_Quartz")
        #expect(line.text == "catJAM catJAM")
    }

    @Test(arguments: [
        ("", SharedLine.Refusal.empty), ("\u{200B}\u{202E}", .empty), (String(repeating: "a", count: 101), .tooLong),
        ("look at evil.example.com now", .link), ("www. nope", .link), ("ask @someone", .link), ("call +358 40 123 4567", .link), ("what a RETARD", .unkind),
    ]) func saysWhyALineStaysBehind(text: String, refusal: SharedLine.Refusal) {
        #expect(SharedLine.refusal(of: text) == refusal)
        #expect(SharedLine(name: "Mika", text: text) == nil)
    }

    @Test func readsTheSitesOwnAddressesAndDropsWhatItWouldNotShow() throws {
        let url = try #require(URL(string: "https://embr.midgarcorp.cc/lumenfox?c=Mika:that+was+insane&c=nobody&c=X:see%20evil.com&c=:KEKW"))
        #expect(SharedLine.lines(in: url) == [SharedLine(name: "Mika", text: "that was insane"), SharedLine(name: nil, text: "KEKW")])
    }

    @Test func aNameIsLettersOrNothing() {
        #expect(SharedLine.name("Мика 2") == "Мика 2")
        #expect(SharedLine.name("free<b>") == nil)
        #expect(SharedLine.name(String(repeating: "a", count: 21)) == nil)
        #expect(SharedLine(name: "x.com", text: "hi")?.name == nil)
    }
}

@Suite struct NamelessChatTests {
    private func message(_ login: String, _ name: String, _ fragments: [ChatFragment], reply: ReplyContext? = nil, notice: ChannelNotice? = nil) -> ChatMessage {
        ChatMessage(id: UUID().uuidString, channelID: "1", timestamp: Date(timeIntervalSince1970: 0), author: ChatUser(id: "u-\(login)", login: login, displayName: name), fragments: fragments, reply: reply, notice: notice)
    }

    private func hidden(_ messages: [ChatMessage]) -> [ChatMessage] {
        NamelessChat.hiding(messages, streamer: "LumenFox") { "Chatter \($0)" }
    }

    @Test func aPersonKeepsOneLetterAndTheStreamerTheirName() {
        let chat = hidden([
            message("mika", "Mika", [.text("gg @LumenFox and @rex")]),
            message("rex", "Rex", [.text("thanks mika, Also "), .mention(MentionRef(userID: "u-mika", login: "mika", displayName: "Mika"))]),
            message("lumenfox", "LumenFox", [.text("love you all")]),
        ])
        #expect(chat.map(\.author.displayName) == ["Chatter A", "Chatter B", "LumenFox"])
        #expect(chat.map(\.plainText) == ["gg @LumenFox and @Chatter B", "thanks Chatter A, Also @Chatter A", "love you all"])
        #expect(!chat.contains { $0.author.id == "u-mika" })
    }

    @Test func repliesAndNoticesLoseTheNamesToo() {
        let reply = ReplyContext(parentMessageID: "p", parentUserID: "u-zoe", parentLogin: "zoe_quartz", parentDisplayName: "Zoe_Quartz", parentText: "rex is right")
        let chat = hidden([
            message("rexplays", "RexPlays", [.text("yes")], reply: reply),
            message("mika", "Mika", [], notice: ChannelNotice(kind: .sub, systemMessage: "Mika subscribed at Tier 1.")),
        ])
        #expect(chat[0].reply?.parentDisplayName == "Chatter A")
        #expect(chat[0].reply?.parentLogin == "nameless")
        #expect(chat[1].notice?.systemMessage == "Chatter C subscribed at Tier 1.")
    }
}

@Suite struct LegibleNamesTests {
    private func message(_ color: ChatColor?) -> ChatMessage {
        ChatMessage(
            id: "1", channelID: "1", timestamp: Date(timeIntervalSince1970: 0),
            author: ChatUser(id: "1", login: "vyxlls", displayName: "Vyxlls", color: color), fragments: [.text("kick it")])
    }

    @Test(arguments: [ChatColor(red: 0, green: 0, blue: 255), ChatColor(red: 0, green: 0, blue: 0), ChatColor(red: 139, green: 0, blue: 0)])
    func aDarkNameReadsOnADarkPicture(color: ChatColor) throws {
        let page = ChatStyle.Ink(0x0D0A14)
        let legible = message(color).legible(on: page)
        let shown = try #require(legible.author.color)
        #expect(ChatStyle.Ink(shown).contrast(with: page) >= 4.9)
        #expect(legible.author.displayName == "Vyxlls")
        #expect(legible.plainText == "kick it")
    }

    @Test func aBrightNameKeepsItsColorAndNoColorStaysNone() {
        let page = ChatStyle.Ink(0x0D0A14)
        let coral = ChatColor(red: 255, green: 127, blue: 80)
        #expect(message(coral).legible(on: page).author.color == coral)
        #expect(message(nil).legible(on: page).author.color == nil)
    }
}
