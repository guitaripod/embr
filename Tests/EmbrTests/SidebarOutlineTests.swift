import EmbrCore
import Foundation
import MidgarKit
import Testing

@testable import Embr

/// The iPhone's sidebar lists every room, live channel and section the iPad's sidebar lists, in the same order, leads
/// with a live channel to watch and sets Founding Member on its stage only for someone who does not have it.
@MainActor
struct SidebarOutlineTests {
    private static let viewer = AuthenticatedUser(id: "1", login: "viewer", displayName: "Viewer", scopes: [])

    private static func stream(_ id: String, _ name: String, game: String = "Just Chatting", viewers: Int = 1_200) -> LiveStream {
        LiveStream(
            id: "s" + id, userID: id, userLogin: name.lowercased(), userName: name, gameID: "", gameName: game, title: "",
            viewerCount: viewers, startedAt: Date(timeIntervalSince1970: 1_760_000_000), language: "en",
            thumbnailURLTemplate: "https://example.com/\(id)-{width}x{height}.jpg")
    }

    private static let live = [
        LiveSidebarModel.Entry(stream: stream("10", "Ember"), isFavorite: true),
        LiveSidebarModel.Entry(stream: stream("11", "Cinder", game: "", viewers: 48), isFavorite: false),
    ]

    private static func row(_ id: String, _ kind: SidebarModel.Kind, symbol: String = "star.fill") -> SidebarModel.Row {
        SidebarModel.Row(id: id, title: id, subtitle: "@" + id, symbol: symbol, badge: nil, alerts: false, kind: kind)
    }

    private static let groups = [
        SidebarModel.Group(section: .recent, title: "Recently Watched", rows: [
            row("recent.30", .channel(id: "30", login: "ash", name: "Ash"), symbol: "clock"),
        ]),
        SidebarModel.Group(section: .nowPlaying, title: "Now Playing", rows: [
            row("now.20", .channel(id: "20", login: "flare", name: "Flare"), symbol: "waveform"),
        ]),
        SidebarModel.Group(section: .chats, title: "Chats", rows: [
            row("chat.21", .chat(id: "21", login: "spark", name: "Spark")),
            row("chat.22", .chat(id: "22", login: "blaze", name: "Blaze")),
        ]),
        SidebarModel.Group(section: .favorites, title: "Favorites", rows: []),
    ]

    private static func iPadListing(signedIn: Bool, live: [LiveSidebarModel.Entry], groups: [SidebarModel.Group]) -> [String] {
        let name = "SidebarOutlineTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return RootTabBarController(settings: SettingsStore(defaults: defaults))
            .tabletSidebarIDs(signedIn: signedIn, live: live, groups: groups)
    }

    @Test(arguments: [true, false], [true, false])
    func thePhoneListsWhatTheIPadListsInItsOrder(signedIn: Bool, full: Bool) {
        let live = full ? Self.live : []
        let groups = full ? Self.groups : []
        let iPad = Self.iPadListing(signedIn: signedIn, live: live, groups: groups)
        let facts = EmbrSidebarOutline.Facts(user: signedIn ? Self.viewer : nil, live: live, groups: groups, isMember: false)
        #expect(EmbrSidebarOutline.listedIDs(facts) == iPad)
        #expect(iPad.first == (signedIn ? "clips" : "top"))
        #expect(iPad.contains("settings"))
    }

    @Test func aFullListingReachesEveryKindOfRowOnce() {
        let ids = EmbrSidebarOutline.listedIDs(EmbrSidebarOutline.Facts(user: Self.viewer, live: Self.live, groups: Self.groups))
        #expect(ids == ["clips", "following", "favorites", "library", "top", "chats", "search", "settings", "live.10", "live.11",
                        "now.20", "chat.21", "chat.22", "recent.30"])
        #expect(Set(ids).count == ids.count)
    }

    @Test func aLiveChannelLeadsAndNothingLeadsWithoutOne() {
        let content = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts(live: Self.live))
        guard case .lead(let lead)? = content.item(EmbrSidebarOutline.Identifier.lead)?.kind else {
            Issue.record("no lead in \(content.structure)")
            return
        }
        #expect(lead.title == "Ember")
        #expect(lead.action == String(localized: "Watch"))
        #expect(lead.detail?.hasPrefix("Just Chatting\u{00A0}· ") == true)
        #expect(content.sections.first?.id == EmbrSidebarOutline.Identifier.lead)
        #expect(EmbrSidebarOutline.content(EmbrSidebarOutline.Facts()).item(EmbrSidebarOutline.Identifier.lead) == nil)
    }

    @Test func embrStudioIsAddedOpenAfterWhatTheIPadLists() {
        let content = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts(user: Self.viewer, live: Self.live, groups: Self.groups))
        let ids = content.sections.flatMap(\.items).map(\.id)
        #expect(ids.firstIndex(of: EmbrSidebarOutline.Identifier.studio) == ids.firstIndex(of: "recent.30").map { $0 + 1 })
        #expect(content.item(EmbrSidebarOutline.Identifier.studio)?.access.isLocked == false)
    }

    @Test func theBugBoardClosesTheListing() {
        let board = MidgarSidebarItem.row("board.row", title: "Report a Bug", symbol: "ladybug")
        let facts = EmbrSidebarOutline.Facts(user: Self.viewer, live: Self.live, groups: Self.groups, board: board)
        #expect(EmbrSidebarOutline.content(facts).sections.last?.items.map(\.id) == ["board.row"])
        #expect(!EmbrSidebarOutline.listedIDs(facts).contains("board.row"))
    }

    /// Founding Member stands on its stage (the sidebar fuses it into its top), priced once StoreKit says, with a flame
    /// of every color for its hand; a member never sees it, and their sidebar's floor glows in the color they wear.
    @Test func foundingMemberStandsUnderTheRoomsOnlyForSomeoneWithoutIt() throws {
        let offered = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts(live: Self.live, isMember: false, memberPrice: "$9.99"))
        let sections = offered.sections.map(\.id)
        #expect(sections.firstIndex(of: EmbrSidebarOutline.Identifier.cards) == sections.firstIndex(of: EmbrSidebarOutline.Identifier.places).map { $0 + 1 })
        guard case .premium(let stage) = try #require(offered.item(EmbrSidebarOutline.Identifier.member)).kind else {
            Issue.record("Founding Member is not on a stage")
            return
        }
        #expect(stage.detail?.contains("$9.99") == true)
        #expect(stage.cards.compactMap { EmbrSidebarOutline.flame(in: $0.art) } == SupporterHeroStage.sidebarFlames)
        #expect(stage.cards.allSatisfy { $0.isCutout })
        let unpriced = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts(live: Self.live, isMember: false))
        if case .premium(let stage) = unpriced.item(EmbrSidebarOutline.Identifier.member)?.kind { #expect(stage.detail == nil) }
        let member = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts(live: Self.live, isMember: true, memberAccent: .mint))
        #expect(member.item(EmbrSidebarOutline.Identifier.member) == nil)
        #expect(member.floor == SupporterHeroStage.look(for: .mint))
        #expect(offered.floor == nil)
        #expect(offered.sections.flatMap(\.items).allSatisfy { !$0.access.isLocked })
    }

    /// A live channel is a row of media: a faint circle until its avatar has loaded, then the avatar, round, with what
    /// it plays under its name and the live meter at its end.
    @Test func aLiveRowWearsItsAvatarOnlyOnceItHasLoaded() {
        var facts = EmbrSidebarOutline.Facts(live: Self.live)
        guard case .row(let bare)? = EmbrSidebarOutline.content(facts).item("live.10")?.kind else {
            Issue.record("no live row")
            return
        }
        #expect(bare.art?.key == EmbrSidebarOutline.Identifier.pendingAvatarArt)
        #expect(bare.art.flatMap { EmbrSidebarOutline.userID(in: $0, prefix: EmbrSidebarOutline.Identifier.avatarArt) } == nil)
        #expect(bare.art?.shape == .circle)
        #expect(bare.isLive)
        facts.avatars = ["10"]
        guard case .row(let dressed)? = EmbrSidebarOutline.content(facts).item("live.10")?.kind, let art = dressed.art else {
            Issue.record("no avatar art")
            return
        }
        #expect(EmbrSidebarOutline.userID(in: art, prefix: EmbrSidebarOutline.Identifier.avatarArt) == "10")
        #expect(dressed.badge == ShortNumber.text(1_200))
    }

    @Test func hidingClipsTakesItOffTheBarAndSidebarAndGivesItsPlaceToTheLibrary() {
        let store = SettingsStore(defaults: UserDefaults(suiteName: "SidebarOutlineTests-\(UUID().uuidString)")!)
        let controller = RootTabBarController(settings: store)
        let withClips = controller.barTabIDs(signedIn: true, showsClips: true)
        #expect(withClips == ["clips", "following", "favorites", "top", "chats"])
        let withoutClips = controller.barTabIDs(signedIn: true, showsClips: false)
        #expect(withoutClips == ["following", "favorites", "library", "top", "chats"])
        #expect(EmbrSidebarOutline.places(signedIn: true, showsClips: false) == [.following, .favorites, .library, .top, .chats, .search, .settings])
        let facts = EmbrSidebarOutline.Facts(user: Self.viewer, live: Self.live, groups: Self.groups, isMember: false, showsClips: false)
        let ids = EmbrSidebarOutline.listedIDs(facts)
        #expect(!ids.contains("clips"))
        #expect(ids.first == "following")
    }

    @Test func theHeaderAndFooterSayWhatTheIPadsSay() {
        let signedIn = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts(user: Self.viewer, live: Self.live))
        #expect(signedIn.header?.name == "Viewer")
        #expect(signedIn.header?.subtitle == "@viewer")
        #expect(signedIn.footer?.text == EmbrSidebarOutline.liveLine(2))
        let signedOut = EmbrSidebarOutline.content(EmbrSidebarOutline.Facts())
        #expect(signedOut.header?.subtitle == String(localized: "Not signed in"))
        #expect(signedOut.footer?.text == String(localized: "No channels live right now"))
    }
}
