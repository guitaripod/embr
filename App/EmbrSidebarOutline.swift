import EmbrCore
import MidgarStage
import MidgarUI
import UIKit

/// What the side of the window lists and in what order, read by the iPad's tab sidebar and the iPhone's sidebar alike,
/// so the phone never lists less than the iPad, nor in another order or other words: the rooms, the channels live now,
/// then the channel on screen, the open chats, the offline favorites and what was watched last. The phone adds the
/// channel to watch now, Founding Member on its stage under the rooms, Embr Studio, which the iPad reaches through
/// Settings, and the way to the bug board, which stands at the foot of the iPad's.
@MainActor
enum EmbrSidebarOutline {
    typealias Tab = RootTabBarController.Tab

    enum Identifier {
        static let lead = "lead"
        static let places = "places"
        static let live = "live"
        static let more = "more"
        static let studio = "studio"
        static let cards = "cards"
        static let member = "card.member"
        static let studioPro = "card.studioPro"
        static let board = "board"
        /// The flames the Founding Member stage hangs, one per color: `flame.ember`.
        static let flameArt = "flame."
        static let avatarArt = "avatar."
        static let thumbnailArt = "thumbnail."
        /// The art of a live channel whose avatar is not known yet: no picture comes for it, so its circle stays faint.
        static let pendingAvatarArt = "pending.avatar"
    }

    /// Whose stage a campaign takes: Studio Pro's when it lowers one of its plans, Founding Member's for anything else.
    enum Campaign {
        case studioPro, other
    }

    /// Everything the iPhone's sidebar is made from, read from the same models the iPad's sidebar shows.
    struct Facts {
        var user: AuthenticatedUser?
        var badges: [Tab: String] = [:]
        var live: [LiveSidebarModel.Entry] = []
        var avatars: Set<String> = []
        var groups: [SidebarModel.Group] = []
        var isMember = true
        /// What Founding Member costs in the viewer's store, once StoreKit has said.
        var memberPrice: String?
        /// The color a member wears, which their sidebar's floor glows in.
        var memberAccent = SupporterAccent.ember
        var showsClips = true
        /// The campaign that has the sidebar's stage right now, when it may speak to this person.
        var campaign: Campaign?
        /// The way to the bug board, which says so when an answer waits there.
        var board: MidgarSidebarItem?
    }

    /// The sections under Live Now, in the order the sidebar shows them.
    static let sections: [SidebarModel.Section] = [.nowPlaying, .chats, .favorites, .recent]

    /// Signed in, Following leads and Favorites sits beside it, the Library after them. Signed out, Top leads, so a
    /// first launch opens on something to watch rather than an empty Favorites list.
    static func places(signedIn: Bool, showsClips: Bool = true) -> [Tab] {
        if signedIn {
            let rooms: [Tab] = [.clips, .following, .favorites, .library, .top, .chats, .search, .settings]
            return showsClips ? rooms : rooms.filter { $0 != .clips }
        }
        return [.top, .favorites, .library, .chats, .search, .settings]
    }

    /// The five a phone's tab bar carries, in thumb order. Search is a tool rather than a room, so it
    /// lives behind the magnifier in every room's bar and in the sidebar, which still lists every room. With Clips on
    /// the bar the Library is reached from the sidebar and from a saved clip's note; without it the Library takes
    /// the place Clips leaves.
    static func barPlaces(signedIn: Bool, showsClips: Bool = true) -> [Tab] {
        if signedIn {
            return showsClips
                ? [.clips, .following, .favorites, .top, .chats]
                : [.following, .favorites, .library, .top, .chats]
        }
        return [.top, .favorites, .library, .chats, .search]
    }

    static func title(of tab: Tab) -> String {
        switch tab {
        case .clips: return String(localized: "Clips")
        case .following: return String(localized: "Following")
        case .favorites: return String(localized: "Favorites")
        case .library: return String(localized: "Library", comment: "The room of saved clips, videos to watch later and videos to continue")
        case .top: return String(localized: "Top")
        case .chats: return String(localized: "Chats")
        case .search: return String(localized: "Search")
        case .settings: return String(localized: "Settings")
        }
    }

    static func symbol(of tab: Tab) -> String {
        switch tab {
        case .clips: return "play.square.stack"
        case .following: return "heart"
        case .favorites: return "star"
        case .library: return "books.vertical"
        case .top: return "chart.line.uptrend.xyaxis"
        case .chats: return "bubble.left.and.bubble.right"
        case .search: return "magnifyingglass"
        case .settings: return "gearshape"
        }
    }

    static func selectedSymbol(of tab: Tab) -> String {
        switch tab {
        case .following, .favorites, .library, .chats, .settings: return symbol(of: tab) + ".fill"
        case .clips: return "play.square.stack.fill"
        case .top, .search: return symbol(of: tab)
        }
    }

    static func place(_ tab: Tab) -> MidgarPlace {
        MidgarPlace(id: tab.rawValue, title: title(of: tab), symbol: symbol(of: tab), selectedSymbol: selectedSymbol(of: tab))
    }

    static var live: MidgarPlace { MidgarPlace(id: Identifier.live, title: liveTitle, symbol: liveSymbol) }

    static var liveTitle: String { String(localized: "Live Now") }
    static let liveSymbol = "dot.radiowaves.left.and.right"

    static func liveID(_ stream: LiveStream) -> String { "live." + stream.userID }

    static func sectionID(_ section: SidebarModel.Section) -> String { "section." + section.rawValue }

    /// Who is browsing: the Twitch name, or the app's own while nobody is signed in.
    static func accountName(_ user: AuthenticatedUser?) -> String {
        user?.displayName ?? String(localized: "Embr")
    }

    static func accountLine(_ user: AuthenticatedUser?) -> String {
        user.map { "@" + $0.login } ?? String(localized: "Not signed in")
    }

    static func liveLine(_ count: Int) -> String {
        count == 0 ? String(localized: "No channels live right now") : String(localized: "\(count) live now")
    }

    /// The channel to watch now, every room, Founding Member on its stage at the top while it is not yours, or Studio Pro
    /// on its own while a campaign lowers it, then every
    /// section the iPad lists, Embr Studio and the way to the bug board; a member's floor glows in the color they wear.
    static func content(_ facts: Facts) -> MidgarSidebarContent {
        var result: [MidgarSidebarSection] = []
        if let first = facts.live.first {
            result.append(MidgarSidebarSection(id: Identifier.lead, items: [MidgarSidebarItem(id: Identifier.lead, kind: .lead(lead(first.stream)))]))
        }
        let rooms = places(signedIn: facts.user != nil, showsClips: facts.showsClips).map { tab in
            MidgarSidebarItem.row(place(tab), badge: facts.badges[tab])
        }
        result.append(MidgarSidebarSection(id: Identifier.places, items: rooms))
        if facts.campaign == .studioPro {
            let card = MidgarSidebarItem(id: Identifier.studioPro, kind: .premium(studioStage))
            result.append(MidgarSidebarSection(id: Identifier.cards, items: [card]))
        } else if !facts.isMember {
            let card = MidgarSidebarItem(id: Identifier.member, kind: .premium(memberStage(price: facts.memberPrice)))
            result.append(MidgarSidebarSection(id: Identifier.cards, items: [card]))
        }
        if !facts.live.isEmpty {
            let rows = facts.live.map { liveRow($0.stream, hasAvatar: facts.avatars.contains($0.stream.userID)) }
            result.append(MidgarSidebarSection(id: Identifier.live, title: liveTitle, items: rows))
        }
        for section in sections {
            guard let group = facts.groups.first(where: { $0.section == section }), !group.rows.isEmpty else { continue }
            result.append(MidgarSidebarSection(id: sectionID(section), title: group.title, items: group.rows.map(row)))
        }
        let studio = MidgarSidebarItem.row(
            Identifier.studio, title: String(localized: "Embr Studio", comment: "Settings row"), symbol: "sparkles.tv.fill",
            tint: MidgarColor(hex: 0x9146FF), symbolStyle: .tile)
        result.append(MidgarSidebarSection(id: Identifier.more, items: [studio]))
        if let board = facts.board {
            result.append(MidgarSidebarSection(id: Identifier.board, items: [board]))
        }
        let header = MidgarSidebarHeader(name: accountName(facts.user), subtitle: accountLine(facts.user))
        let footer = MidgarSidebarFooter(text: liveLine(facts.live.count), symbol: liveSymbol)
        let floor = facts.isMember ? SupporterHeroStage.look(for: facts.memberAccent) : nil
        return MidgarSidebarContent(header: header, sections: result, footer: footer, floor: floor)
    }

    /// The ids the iPhone lists from the outline, in order, without what only the phone adds: what a test holds to the
    /// iPad's.
    static func listedIDs(_ facts: Facts) -> [String] {
        let cards: Set<String> = [Identifier.lead, Identifier.more, Identifier.cards, Identifier.board]
        return content(facts).sections.filter { !cards.contains($0.id) }.flatMap(\.items).map(\.id)
    }

    /// The user id an art key stands for, when it has `prefix`.
    static func userID(in art: MidgarSidebarArt, prefix: String) -> String? {
        art.key.hasPrefix(prefix) ? String(art.key.dropFirst(prefix.count)) : nil
    }

    private static func lead(_ stream: LiveStream) -> MidgarSidebarLead {
        let viewers = Counted.viewers(stream.viewerCount)
        return MidgarSidebarLead(
            action: String(localized: "Watch"), actionSymbol: "play.fill", title: stream.userName,
            detail: [stream.gameName, viewers].filter { !$0.isEmpty }.dotted,
            art: MidgarSidebarArt(Identifier.thumbnailArt + stream.userID), shape: .wide, placeholderSymbol: "play.rectangle.fill",
            tint: liveTint, isLive: true)
    }

    /// The red a stream wears while it is live, as Twitch marks it.
    static let liveTint = MidgarColor(hex: 0xEB0400)

    /// A live channel as a row of media: its round avatar once its picture is known, what it plays under its name, its
    /// viewers and the live meter at its end. Until the avatar is known a faint circle holds its place.
    private static func liveRow(_ stream: LiveStream, hasAvatar: Bool) -> MidgarSidebarItem {
        .row(
            liveID(stream), title: stream.userName, symbol: "person.fill", badge: ShortNumber.text(stream.viewerCount),
            art: MidgarSidebarArt(hasAvatar ? Identifier.avatarArt + stream.userID : Identifier.pendingAvatarArt, shape: .circle),
            spokenLabel: stream.gameName.isEmpty ? stream.userName : "\(stream.userName), \(stream.gameName)",
            tint: liveTint, subtitle: stream.gameName.isEmpty ? nil : stream.gameName, isLive: true)
    }

    private static func row(_ row: SidebarModel.Row) -> MidgarSidebarItem {
        .row(row.id, title: row.title, symbol: row.symbol, badge: row.badge, spokenLabel: row.subtitle.map { "\(row.title), \($0)" })
    }

    /// Founding Member on the stage its fitting room opens on: a hand of flames, one in each color a member can wear,
    /// the light taking the color of the flame in front. The action opens the fitting room; nothing is bought from here.
    static func memberStage(price: String?) -> MidgarSidebarPremium {
        MidgarSidebarPremium(
            name: SupporterCopy.name(number: nil), symbol: "flame.fill", title: SupporterCopy.invitation,
            body: String(localized: "Themes, app icons, chat fonts and a badge everyone sees."),
            action: String(localized: "Try It On"),
            detail: price.map { String(localized: "\($0) once, yours on every device", comment: "Founding Member price in the sidebar") },
            look: SupporterHeroStage.sidebarLook,
            cards: SupporterHeroStage.sidebarFlames.map { MidgarSidebarPremium.Card(MidgarSidebarArt(Identifier.flameArt + $0.rawValue), isCutout: true) },
            tint: MidgarColor(SupporterAccent.ember.color)
        )
    }

    /// Studio Pro on a stage of its own, which stands only while a campaign puts its own words on it.
    static var studioStage: MidgarSidebarPremium {
        MidgarSidebarPremium(
            name: String(localized: "Studio Pro", comment: "Studio settings"), symbol: "sparkles.tv.fill",
            title: String(localized: "Run your stream from anywhere in the room.", comment: "Paywall title, iPhone"),
            body: String(localized: "Snooze and run ad breaks, alert sounds, the stream recap, moderator mode and quick messages, on iPhone, iPad and Apple TV.", comment: "Studio settings footer"),
            action: String(localized: "Get Studio Pro", comment: "Studio settings"), look: SupporterHeroStage.studioLook, tint: MidgarColor(StudioPalette.ember)
        )
    }

    /// The accent whose flame `art` stands for, when it is one of the stage's.
    static func flame(in art: MidgarSidebarArt) -> SupporterAccent? {
        art.key.hasPrefix(Identifier.flameArt) ? SupporterAccent(rawValue: String(art.key.dropFirst(Identifier.flameArt.count))) : nil
    }
}
