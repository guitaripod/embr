import Foundation
import Testing
@testable import EmbrCore

@Suite struct SearchTextTests {
    @Test func foldsCaseAccentsAndPunctuation() {
        #expect(SearchText.normalized("God of War: Ragnarök") == "god of war ragnarok")
        #expect(SearchText.compact("godofwar_jigsaw") == "godofwarjigsaw")
        #expect(SearchText.normalized("  Pokémon   Legends ") == "pokemon legends")
    }

    @Test func gradesMatches() {
        #expect(SearchText.match("god of war", in: "God of War") == .exact)
        #expect(SearchText.match("godofwar", in: "God of War") == .exact)
        #expect(SearchText.match("god of war", in: "God of War Ragnarök") == .prefix)
        #expect(SearchText.match("god of war", in: "godofwar_jigsaw") == .prefix)
        #expect(SearchText.match("war god", in: "God of War") == .allWords)
        #expect(SearchText.match("ofwar", in: "God of War") == .contains)
        #expect(SearchText.match("war zone", in: "God of War") == .someWords)
        #expect(SearchText.match("fortnite", in: "God of War") == .none)
        #expect(SearchText.match("", in: "God of War") == .none)
    }

    @Test func highlightsWordStartsAndLogins() {
        let name = "God of War Ragnarök"
        let marked = SearchText.highlights(of: "god war", in: name).map { String(name[$0]) }
        #expect(marked == ["God", "War"])
        let login = "godofwar_jigsaw"
        #expect(SearchText.highlights(of: "god of war", in: login).map { String(login[$0]) } == ["godofwar"])
        let camel = "LumenFox"
        #expect(SearchText.highlights(of: "fox", in: camel).map { String(camel[$0]) } == ["Fox"])
        #expect(SearchText.highlights(of: "zz", in: camel).isEmpty)
    }
}

@Suite struct BoxArtTests {
    @Test func searchArtAtAFixedSizeIsAskedForAtTheSizeShown() {
        let fixed = GameCategory(id: "1", name: "God of War", boxArtURLTemplate: "https://static-cdn.jtvnw.net/ttv-boxart/6369_IGDB-52x72.jpg")
        #expect(fixed.boxArtURL(width: 432, height: 576)?.absoluteString == "https://static-cdn.jtvnw.net/ttv-boxart/6369_IGDB-432x576.jpg")
        let template = GameCategory(id: "2", name: "Fortnite", boxArtURLTemplate: "https://static-cdn.jtvnw.net/ttv-boxart/33214-{width}x{height}.jpg")
        #expect(template.boxArtURL(width: 300, height: 400)?.absoluteString == "https://static-cdn.jtvnw.net/ttv-boxart/33214-300x400.jpg")
        let bare = GameCategory(id: "3", name: "Demo", boxArtURLTemplate: "https://demo.embr/box/9101/52x72")
        #expect(bare.boxArtURL(width: 10, height: 20)?.absoluteString == "https://demo.embr/box/9101/10x20")
        let sizeless = GameCategory(id: "4", name: "Odd", boxArtURLTemplate: "https://cdn.example/1200x800/art.jpg")
        #expect(sizeless.boxArtURL(width: 10, height: 20)?.absoluteString == "https://cdn.example/1200x800/art.jpg")
    }
}

@Suite struct SearchRankingTests {
    private func category(_ id: String, _ name: String) -> GameCategory {
        GameCategory(id: id, name: name, boxArtURLTemplate: "")
    }

    private func stream(_ user: String, game: String = "g", viewers: Int, startedAgo: TimeInterval = 3600, language: String = "en", mature: Bool = false) -> LiveStream {
        LiveStream(
            id: "s" + user, userID: user, userLogin: user, userName: user.capitalized, gameID: game, gameName: "Game " + game,
            title: "", viewerCount: viewers, startedAt: Date(timeIntervalSince1970: 1_000_000 - startedAgo), language: language,
            thumbnailURLTemplate: "", isMature: mature)
    }

    private func channel(_ id: String, login: String, live: Bool = false, game: String = "", language: String = "en") -> ChannelInfo {
        ChannelInfo(id: id, broadcasterLogin: login, broadcasterName: login, gameID: "", gameName: game, title: "", language: language, isLive: live)
    }

    @Test func exactNameLeadsAndDuplicatesFoldIntoTheWatchedOne() {
        let found = [
            category("a", "God of War II"), category("b", "God of War"), category("c", "God of War: Ghost of Sparta"),
            category("d", "God of War: Ghost of Sparta"), category("e", "God of War Ragnarök"),
        ]
        let live = ["b": CategoryLiveTotal(viewers: 900, channels: 12), "d": CategoryLiveTotal(viewers: 40, channels: 2),
                    "e": CategoryLiveTotal(viewers: 5_000, channels: 30)]
        let ranked = SearchRanking.categories(found, query: "god of war", live: live)
        #expect(ranked.map(\.id) == ["b", "e", "d", "a"])
        #expect(ranked.first?.viewers == 900)
        #expect(SearchRanking.spotlight(ranked)?.id == "b")
        #expect(SearchRanking.categories(found, query: "god of war", live: live, sort: .viewers).map(\.id) == ["e", "b", "d", "a"])
        #expect(SearchRanking.categories(found, query: "god of war", live: live, sort: .name).first?.id == "b")
    }

    @Test func channelsNamedForTheSearchLeadThenLiveByAudience() {
        let found = [
            channel("1", login: "godofwar_jigsaw", live: true, game: "Counter-Strike"),
            channel("2", login: "kratosfan", live: true, game: "God of War"),
            channel("3", login: "godofwar", live: false),
            channel("4", login: "smallgod", live: true, game: "God of War", language: "fi"),
        ]
        let streams = ["1": stream("1", viewers: 10), "2": stream("2", viewers: 20_000), "4": stream("4", viewers: 3, language: "fi")]
        let ranked = SearchRanking.channels(found, query: "god of war", streams: streams)
        #expect(ranked.first?.id == "3")
        #expect(ranked.map(\.id).firstIndex(of: "1")! < ranked.map(\.id).firstIndex(of: "4")!)
        #expect(SearchRanking.channels(found, query: "god of war", streams: streams, sort: .viewers).map(\.id) == ["2", "1", "4", "3"])
        #expect(SearchRanking.channels(found, query: "god of war", streams: streams, language: "fi").map(\.id) == ["4"])
        #expect(SearchRanking.languages(channels: found, streams: []).map(\.code) == ["en", "fi"])
    }

    @Test func liveTotalsCountEachStreamOnce() {
        let streams = [stream("1", game: "x", viewers: 10), stream("1", game: "x", viewers: 10), stream("2", game: "x", viewers: 5)]
        #expect(SearchRanking.liveTotals(streams)["x"] == CategoryLiveTotal(viewers: 15, channels: 2))
        #expect(SearchRanking.popularity(0) == 0)
        #expect(SearchRanking.popularity(1_000_000) == 1)
        #expect(SearchRanking.baseLanguage("en-GB") == "en")
    }
}

@Suite struct CategoryTasteTests {
    private let day: TimeInterval = 24 * 60 * 60

    @Test func recentWatchingOutweighsAnOldBinge() {
        var taste = CategoryTaste()
        let start = Date(timeIntervalSince1970: 0)
        for _ in 0..<6 { taste.note(id: "old", name: "Old", weight: CategoryTaste.watchWeight, at: start) }
        taste.note(id: "new", name: "New", weight: CategoryTaste.watchWeight, at: start.addingTimeInterval(55 * day))
        taste.note(id: "new", name: "New", weight: CategoryTaste.visitWeight, at: start.addingTimeInterval(56 * day))
        let ranked = taste.ranked(at: start.addingTimeInterval(56 * day))
        #expect(ranked.map(\.category.id) == ["new", "old"])
        let halfLater = taste.ranked(at: start.addingTimeInterval(56 * day + CategoryTaste.halfLife))
        #expect(abs(halfLater[0].weight - ranked[0].weight / 2) < 0.0001)
    }

    @Test func keepsTheStrongestAndLearnsArt() {
        var taste = CategoryTaste()
        let now = Date(timeIntervalSince1970: 0)
        for index in 0..<(CategoryTaste.limit + 5) {
            taste.note(id: "\(index)", name: "C\(index)", weight: Double(index + 1), at: now)
        }
        #expect(taste.entries.count == CategoryTaste.limit)
        #expect(!taste.entries.contains { $0.id == "0" })
        taste.learnArt([GameCategory(id: "44", name: "C44", boxArtURLTemplate: "art")])
        #expect(taste.entries.first { $0.id == "44" }?.boxArtURLTemplate == "art")
        taste.note(id: "", name: "x", weight: 1, at: now)
        #expect(taste.entries.count == CategoryTaste.limit)
    }

    @Test func aMutedCategoryStaysOutUntilWatched() throws {
        var taste = CategoryTaste()
        taste.note(id: "rpg", name: "RPG", weight: 3)
        taste.mute(id: "rpg")
        let live = [LiveStream(id: "1", userID: "u", userLogin: "u", userName: "U", gameID: "rpg", gameName: "RPG", title: "",
                               viewerCount: 1, startedAt: Date(), language: "en", thumbnailURLTemplate: "")]
        #expect(taste.blended(with: live).isEmpty)
        taste.note(id: "rpg", name: "RPG", weight: CategoryTaste.visitWeight)
        #expect(taste.ranked().isEmpty)
        let decoded = try JSONDecoder().decode(CategoryTaste.self, from: JSONEncoder().encode(taste))
        #expect(decoded == taste)
        #expect(try JSONDecoder().decode(CategoryTaste.self, from: Data("{}".utf8)) == CategoryTaste())
        taste.note(id: "rpg", name: "RPG", weight: CategoryTaste.watchWeight)
        #expect(taste.ranked().map(\.category.id) == ["rpg"])
        #expect(taste.muted.isEmpty)
    }

    @Test func ownLiveChannelsStandInForHistory() {
        let live = [
            LiveStream(id: "1", userID: "u", userLogin: "u", userName: "U", gameID: "rpg", gameName: "RPG", title: "",
                       viewerCount: 1, startedAt: Date(), language: "en", thumbnailURLTemplate: ""),
        ]
        let blended = CategoryTaste().blended(with: live)
        #expect(blended.map(\.category.id) == ["rpg"])
        #expect(blended.first?.weight == 1)
    }
}

@Suite struct CategoryRankHistoryTests {
    private let hour: TimeInterval = 60 * 60

    private func top(_ ids: [String]) -> [GameCategory] {
        ids.map { GameCategory(id: $0, name: $0, boxArtURLTemplate: "") }
    }

    @Test func climbersRiseAgainstAHalfDayOldBaseline() {
        let start = Date(timeIntervalSince1970: 0)
        let before = (1...100).map { "c\($0)" }
        var history = CategoryRankHistory()
        history.record(top(before), at: start)
        history.record(top(before), at: start.addingTimeInterval(1 * hour))
        #expect(history.snapshots.count == 1)
        var now = before
        now.remove(at: 39)
        now.insert("c40", at: 9)
        now.insert("newcomer", at: 14)
        let later = start.addingTimeInterval(12 * hour)
        let rising = history.rising(in: top(now), at: later)
        #expect(rising.map(\.id) == ["newcomer", "c40"])
        #expect(rising.first?.climb == nil)
        #expect(rising.last?.climb == 30)
        #expect(history.rising(in: top(now), at: start.addingTimeInterval(2 * hour)).isEmpty)
    }

    @Test func ignoresShortListsAndForgetsOldDays() {
        var history = CategoryRankHistory()
        let start = Date(timeIntervalSince1970: 0)
        history.record(top(["a", "b"]), at: start)
        #expect(history.snapshots.isEmpty)
        let list = (1...30).map { "c\($0)" }
        history.record(top(list), at: start)
        history.record(top(list), at: start.addingTimeInterval(80 * hour))
        #expect(history.snapshots.count == 1)
    }
}

@Suite struct SearchHomeTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func stream(_ user: String, game: String, viewers: Int, startedAgo: TimeInterval = 3 * 3600, language: String = "en") -> LiveStream {
        LiveStream(id: "s" + user, userID: user, userLogin: user, userName: user, gameID: game, gameName: "Game " + game, title: "",
                   viewerCount: viewers, startedAt: now.addingTimeInterval(-startedAgo), language: language, thumbnailURLTemplate: "")
    }

    @Test func ownChannelsLeadByClosenessWithFreshStreamsLifted() {
        let circle = SearchHome.Circle(favorites: ["fav"], followed: ["fol", "fresh"], watched: ["w1", "fol"])
        let live = [stream("fol", game: "a", viewers: 50_000), stream("fav", game: "a", viewers: 10),
                    stream("fresh", game: "a", viewers: 5, startedAgo: 600), stream("stranger", game: "a", viewers: 90_000)]
        let order = SearchHome.jumpBackIn(circle: circle, live: live, now: now).map(\.userID)
        #expect(order == ["fresh", "fol", "fav"])
    }

    @Test func forYouSpreadsAcrossCategoriesSkipsKnownChannelsAndPrefersReadableOnes() {
        let circle = SearchHome.Circle(favorites: ["known"], followed: [], watched: [])
        let taste = [WeightedCategory(category: GameCategory(id: "rpg", name: "RPG", boxArtURLTemplate: ""), weight: 1),
                     WeightedCategory(category: GameCategory(id: "fps", name: "FPS", boxArtURLTemplate: ""), weight: 0.6)]
        var streams = (1...6).map { stream("r\($0)", game: "rpg", viewers: 1_000 * $0) }
        streams += [stream("f1", game: "fps", viewers: 500), stream("known", game: "rpg", viewers: 99_999),
                    stream("ko", game: "rpg", viewers: 80_000, language: "ko"), stream("other", game: "kart", viewers: 70_000)]
        let picked = SearchHome.forYou(circle: circle, taste: taste, streams: streams, languages: ["en"], now: now).map(\.userID)
        #expect(!picked.contains("known"))
        #expect(!picked.contains("other"))
        #expect(Array(picked.prefix(3)) == ["r6", "r5", "f1"])
        #expect(picked.firstIndex(of: "ko")! > picked.firstIndex(of: "r1")!)
    }

    @Test func planCarriesCategoriesWithLiveTotals() {
        let taste = [WeightedCategory(category: GameCategory(id: "rpg", name: "RPG", boxArtURLTemplate: ""), weight: 1)]
        let home = SearchHome.plan(
            circle: SearchHome.Circle(favorites: [], followed: [], watched: []), ownLive: [],
            taste: taste, tasteStreams: [stream("a", game: "rpg", viewers: 7), stream("b", game: "rpg", viewers: 3)],
            rising: [], languages: ["en-US"], now: now)
        #expect(home.yourCategories.first?.viewers == 10)
        #expect(home.yourCategories.first?.liveChannels == 2)
        #expect(home.forYou.count == 2)
        #expect(home.jumpBackIn.isEmpty)
    }
}
