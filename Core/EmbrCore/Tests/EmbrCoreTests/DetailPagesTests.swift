import Foundation
import Testing
@testable import EmbrCore

@Suite("Detail pages")
struct DetailPagesTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/Details"))
        return try Data(contentsOf: url)
    }

    @Test("IGDB's multiquery answer reads into the game, its time to beat and its Steam id")
    func igdbGame() throws {
        let game = try #require(try IGDBGameQuery.decode(try fixture("igdb-multiquery")))
        #expect(game.igdbID == 119133)
        #expect(game.name == "Elden Ring")
        #expect(game.developers == ["FromSoftware"])
        #expect(game.publishers == ["Bandai Namco Entertainment", "FromSoftware"])
        #expect(game.genres.contains("RPG"))
        #expect(game.engines == ["Dantelion"])
        #expect(game.steamAppID == 1245620)
        #expect(game.criticScore.map { Int($0.rounded()) } == 97)
        #expect(game.coverImageID == "co4jni")
        #expect(game.backdropImageID == "ar76sb")
        #expect(!game.artworkImageIDs.contains("ar3m1o"))
        #expect(game.videos.first?.youTubeID == "D1mDo1CEMuE")
        #expect(game.timeToBeat?.normally == 414_000)
        #expect(game.timeToBeat?.submissions == 29)
        #expect(game.expansions.map(\.name) == ["Elden Ring: Shadow of the Erdtree"])
        #expect(game.firstRelease == Date(timeIntervalSince1970: 1_645_747_200))
        #expect(game.orderedWebsites.first?.kind == .official || game.orderedWebsites.first?.kind == .steam)
        #expect(!game.orderedWebsites.contains { $0.kind == .twitch || $0.kind == .wikipedia })
        #expect(game.wikipediaURL?.absoluteString == "https://en.wikipedia.org/wiki/Elden_Ring")
        #expect(IGDBGameDetail.imageURL("co4jni", size: "cover_big")?.absoluteString == "https://images.igdb.com/igdb/image/upload/t_cover_big/co4jni.jpg")
    }

    @Test("The multiquery body asks for one game by id in all three queries")
    func igdbBody() {
        let body = IGDBGameQuery.body(igdbID: 42)
        #expect(body.contains("where id = 42;"))
        #expect(body.contains("where game_id = 42;"))
        #expect(body.contains("where game = 42 & external_game_source = 1;"))
    }

    @Test("IGDB with no such game reads as nil")
    func igdbMissing() throws {
        let data = Data(#"[{"name":"game","result":[]},{"name":"ttb","result":[]},{"name":"steam","result":[]}]"#.utf8)
        #expect(try IGDBGameQuery.decode(data) == nil)
    }

    @Test("Steam's store answer keeps the price, Metacritic and playable trailers")
    func steam() throws {
        let steam = try #require(try SteamGameDetail.decode(try fixture("steam-appdetails"), appID: 1245620))
        #expect(steam.metacritic == 94)
        #expect(steam.price?.discountPercent == 35)
        #expect(steam.price?.formatted == "38,99€")
        #expect(steam.trailers.count == 2)
        #expect(steam.trailers.first?.streamURL.pathExtension == "m3u8")
        #expect(steam.achievements == 42)
        #expect(steam.controllerSupport)
        #expect(steam.systems == ["Windows"])
        #expect(try SteamGameDetail.decode(Data(#"{"5":{"success":false}}"#.utf8), appID: 5) == nil)
        #expect(SteamGameDetail.decodePlayers(Data(#"{"response":{"player_count":39285,"result":1}}"#.utf8)) == 39285)
        #expect(SteamGameDetail.decodePlayers(Data(#"{"response":{"result":42}}"#.utf8)) == nil)
        #expect(SteamGameDetail.detailsURL(appID: 7, countryCode: "FI")?.absoluteString == "https://store.steampowered.com/api/appdetails?appids=7&cc=fi")
    }

    @Test("SteamSpy's counts become Steam's verdict words")
    func steamReviews() throws {
        let reviews = try #require(SteamReviews.decode(try fixture("steamspy")))
        #expect(reviews.percentPositive == 93)
        #expect(reviews.verdict == .veryPositive)
        #expect(reviews.ownersRange?.low == 20_000_000)
        #expect(SteamReviews(positive: 960, negative: 40).verdict == .overwhelminglyPositive)
        #expect(SteamReviews(positive: 96, negative: 4).verdict == .veryPositive)
        #expect(SteamReviews(positive: 50, negative: 50).verdict == .mixed)
        #expect(SteamReviews(positive: 5, negative: 995).verdict == .overwhelminglyNegative)
        #expect(SteamReviews(positive: 3, negative: 2).verdict == nil)
        #expect(SteamReviews.decode(Data(#"{"positive":0,"negative":0}"#.utf8)) == nil)
    }

    @Test("Grokipedia's search keeps only titles that are the subject's own name")
    func grokipediaCandidates() throws {
        let slugs = Grokipedia.candidates(fromSearch: try fixture("grokipedia-search"), for: .game(name: "ELDEN RING™"))
        #expect(slugs.first == "Elden_Ring")
        #expect(!slugs.contains("Melina_Elden_Ring"))
        let people = Data(#"{"results":[{"slug":"Imane_Pokimane_Anys","title":"Imane 'Pokimane' Anys"},{"slug":"Pokimane","title":"Pokimane"},{"slug":"Ninja_(streamer)","title":"Ninja (streamer)"}]}"#.utf8)
        #expect(Grokipedia.candidates(fromSearch: people, for: .streamer(login: "pokimane", displayName: "pokimane")) == ["Pokimane"])
        #expect(Grokipedia.candidates(fromSearch: people, for: .streamer(login: "ninja", displayName: "Ninja")) == ["Ninja_(streamer)"])
        #expect(Grokipedia.candidates(fromSearch: Data("nope".utf8), for: .game(name: "X")).isEmpty)
    }

    @Test("A Grokipedia page reads into a clean lead and sections, tables as bullets")
    func grokipediaArticle() throws {
        let article = try #require(Grokipedia.article(fromPage: try fixture("grokipedia-page"), for: .game(name: "Elden Ring")))
        #expect(article.title == "Elden Ring")
        #expect(article.leadParagraphs.first?.hasPrefix("Elden Ring is a 2022 action role-playing game developed by FromSoftware") == true)
        let everything = (article.lead + article.sections.flatMap(\.blocks)).map { block -> String in
            switch block { case .paragraph(let text), .bullet(let text): text }
        }.joined(separator: "\n")
        #expect(!everything.contains("]("))
        #expect(!everything.contains("**"))
        #expect(!everything.contains("|"))
        #expect(article.chapters.first?.title == "Gameplay")
        let timeline = try #require(article.sections.first { $0.title == "Development timeline" })
        #expect(timeline.blocks.contains(.bullet("June 2019: Elden Ring announced at E3 2019.")))
        #expect(article.pageURL?.absoluteString == "https://grokipedia.com/page/Elden_Ring")
        #expect(Grokipedia.article(fromPage: try fixture("grokipedia-page"), for: .streamer(login: "eldenring", displayName: "EldenRing")) == nil)
    }

    @Test("Markdown inline marks come off and links keep their words")
    func grokipediaInline() {
        let noted = Grokipedia.parse(markdown: "# Asmongold\n\n<!--Infobox Start [YouTube Personalities]-->\n\n<!--Infobox\nEnd-->\n\nZack is a <!-- check -->streamer.", slug: "Asmongold", title: "Asmongold")
        #expect(noted?.lead == [.paragraph("Zack is a streamer.")])
        #expect(Grokipedia.inline("_Elden Ring_ by [FromSoftware](/page/FromSoftware).[](https://x.y/z)") == "Elden Ring by FromSoftware.")
        #expect(Grokipedia.inline("**Bold** and *italic* and snake_case_word") == "Bold and italic and snake_case_word")
        #expect(Grokipedia.normalized("ELDEN RING™") == Grokipedia.normalized("_Elden Ring_"))
    }

    @Test("Twitch's GQL profile reads socials, panels, broadcasts, emotes and clips")
    func profile() throws {
        let profile = try #require(try TwitchDetailGQL.decodeProfile(try fixture("gql-profile")))
        #expect(profile.login == "pokimane")
        #expect(profile.isPartner)
        #expect((profile.followers ?? 0) > 9_000_000)
        #expect(profile.socials.map(\.name).contains("youtube"))
        #expect(profile.broadcasts.count == 12)
        #expect(profile.broadcasts.first?.gameName == "Just Chatting")
        #expect(profile.emotes.allSatisfy { $0.tier >= 1 })
        #expect(profile.topClipIDs.count > 2)
        #expect(profile.bannerURL != nil)
        #expect(profile.colorHex == "E1B5D9")
        #expect(try TwitchDetailGQL.decodeProfile(Data(#"{"data":{"user":null}}"#.utf8)) == nil)
    }

    @Test("A profile request is one raw GQL query with the login as a variable")
    func profileRequest() throws {
        let request = TwitchDetailGQL.profileRequest(login: "someone")
        let body = try #require(try JSONSerialization.jsonObject(with: request.body ?? Data()) as? [String: Any])
        #expect((body["variables"] as? [String: String])?["login"] == "someone")
        #expect((body["query"] as? String)?.contains("socialMedias") == true)
        #expect(request.headers["Client-ID"] == GQLPlayback.webClientID)
    }

    @Test("Twitch's GQL game reads viewers, channels, followers and the week's clips")
    func game() throws {
        let stats = try #require(try TwitchDetailGQL.decodeGame(try fixture("gql-game")))
        #expect(stats.id == "512953")
        #expect(stats.viewers > 0 && stats.channels > 0 && stats.followers > 1_000_000)
        #expect(stats.tags.contains("RPG"))
        #expect(!stats.topClipIDs.isEmpty)
    }

    @Test("Stream habits count days, hours, the usual start and the share of each game")
    func habits() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Helsinki"))
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 21, minute: 58)))
        let day: TimeInterval = 86_400
        let broadcasts: [StreamerProfile.Broadcast] = [
            .init(startedAt: monday, length: 4 * 3600, gameID: "1", gameName: "Chess"),
            .init(startedAt: monday.addingTimeInterval(2 * day + 7 * 60), length: 2 * 3600, gameID: "2", gameName: "Elden Ring"),
            .init(startedAt: monday.addingTimeInterval(7 * day - 30 * 60), length: 6 * 3600, gameID: "1", gameName: "Chess"),
            .init(startedAt: monday.addingTimeInterval(9 * day + 2 * 3600), length: 0, gameID: "3", gameName: "Skipped"),
        ]
        let habits = try #require(StreamHabits.read(broadcasts, now: monday.addingTimeInterval(14 * day), calendar: calendar))
        #expect(habits.broadcasts == 3)
        #expect(habits.spanDays == 14)
        #expect(habits.averageLength == 4 * 3600)
        #expect(habits.longest == 6 * 3600)
        #expect(habits.perWeek == 1.5)
        #expect(habits.weekdays[1] == 2)
        #expect(habits.weekdays[3] == 1)
        #expect(habits.usualStartHour == 21)
        #expect(habits.categories.map(\.name) == ["Chess", "Elden Ring"])
        #expect(abs(habits.categories[0].share - 10.0 / 12.0) < 0.0001)
        #expect(StreamHabits.read(Array(broadcasts.prefix(2)), now: monday.addingTimeInterval(day * 3), calendar: calendar) == nil)
    }
}
