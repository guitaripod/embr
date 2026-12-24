import UIKit
import EmbrCore

/// The words and colors the activity page puts on each moment, section and person.
enum ActivityFormat {
    /// What one entry was, as a short phrase in a story: "Subscribed · Tier 3", "Cheered 500 bits".
    static func phrase(_ entry: ActivityEntry) -> String {
        switch entry.kind {
        case .follow:
            String(localized: "Followed", comment: "Studio activity, one step of a person's story")
        case .subscription:
            entry.isPrime
                ? String(localized: "Subscribed with Prime", comment: "Studio activity, one step of a person's story")
                : entry.tier > 1
                    ? String(localized: "Subscribed at Tier \(entry.tier)", comment: "Studio activity, one step of a person's story")
                    : String(localized: "Subscribed", comment: "Studio activity, one step of a person's story")
        case .resubscription:
            String(localized: "Resubscribed for \(entry.amount) months", comment: "Studio activity, one step of a person's story")
        case .giftedSub:
            entry.detail.isEmpty
                ? String(localized: "Gifted a sub", comment: "Studio activity, one step of a person's story")
                : String(localized: "Gifted a sub to \(entry.detail)", comment: "Studio activity, one step of a person's story")
        case .giftBomb:
            entry.amount == 1
                ? String(localized: "Gifted a sub", comment: "Studio activity, one step of a person's story")
                : String(localized: "Gifted \(entry.amount) subs", comment: "Studio activity, one step of a person's story")
        case .cheer:
            String(localized: "Cheered \(entry.amount.formatted()) bits", comment: "Studio activity, one step of a person's story")
        case .powerUp:
            String(localized: "Used \(entry.detail) for \(entry.amount.formatted()) bits", comment: "Studio activity, a Power-up")
        case .raid:
            String(localized: "Raided with \(entry.amount.formatted()) viewers", comment: "Studio activity, one step of a person's story")
        case .redemption:
            String(localized: "Redeemed \(entry.detail)", comment: "Studio activity, one step of a person's story")
        case .charity:
            String(localized: "Donated \(donation(entry)) to \(entry.detail)", comment: "Studio activity, a charity donation")
        }
    }

    static func donation(_ entry: ActivityEntry) -> String {
        entry.donation.formatted(.currency(code: entry.currency.isEmpty ? "USD" : entry.currency))
    }

    static func name(_ entry: ActivityEntry) -> String {
        entry.userName.isEmpty ? String(localized: "Anonymous", comment: "Studio activity, an anonymous gifter or cheerer") : entry.userName
    }

    /// A row's title: the person, or how many followed together.
    static func title(_ moment: ActivityMoment) -> String {
        switch moment.shape {
        case .followWave:
            String(localized: "\(moment.entries.count) new followers", comment: "Studio activity, follows that arrived together")
        case .person:
            moment.entries.first.map(name) ?? ""
        }
    }

    /// A row's story: each step in the order it happened, or the names in a wave of follows.
    static func story(_ moment: ActivityMoment) -> String {
        switch moment.shape {
        case .followWave:
            let names = moment.chronological.map(name)
            let shown = names.prefix(6)
            let rest = names.count - shown.count
            let list = shown.joined(separator: ", ")
            return rest > 0 ? String(localized: "\(list) and \(rest) more", comment: "Studio activity, the names in a wave of follows").holdingNumbers : list
        case .person:
            return moment.chronological.map(phrase).dotted
        }
    }

    /// What the person wrote, the newest first, without the cheermote that only says how many bits it was.
    static func message(_ moment: ActivityMoment) -> String? {
        guard moment.shape == .person else { return nil }
        for entry in moment.entries where !entry.message.isEmpty {
            let text = spoken(entry.message)
            if !text.isEmpty { return text }
        }
        return nil
    }

    /// A message without its cheermotes ("Cheer500"), which only repeat how many bits it was.
    static func spoken(_ message: String) -> String {
        message.split(separator: " ").filter { !isCheermote($0) }.joined(separator: " ")
    }

    private static func isCheermote(_ word: Substring) -> Bool {
        guard let digits = word.firstIndex(where: \.isNumber), digits > word.startIndex else { return false }
        return word[digits...].allSatisfy(\.isNumber) && word[..<digits].allSatisfy(\.isLetter)
    }

    static func symbol(_ kind: ActivityEntry.Kind) -> String {
        switch kind {
        case .follow: "heart.fill"
        case .subscription, .resubscription: "star.fill"
        case .giftedSub, .giftBomb: "gift.fill"
        case .cheer: "diamond.fill"
        case .powerUp: "bolt.fill"
        case .raid: "person.3.fill"
        case .redemption: "sparkles"
        case .charity: "hands.and.sparkles.fill"
        }
    }

    static func tint(_ kind: ActivityEntry.Kind) -> UIColor {
        switch kind {
        case .follow: UIColor(red: 0.61, green: 0.83, blue: 1, alpha: 1)
        case .subscription, .resubscription: UIColor(red: 0.79, green: 0.66, blue: 1, alpha: 1)
        case .giftedSub, .giftBomb, .charity: StudioPalette.emberLight
        case .cheer, .powerUp: UIColor(red: 1, green: 0.83, blue: 0.42, alpha: 1)
        case .raid: UIColor(red: 1, green: 0.6, blue: 0.66, alpha: 1)
        case .redemption: UIColor(red: 0.56, green: 0.94, blue: 0.78, alpha: 1)
        }
    }

    /// Whether a moment is one of the night's big ones, which the page lights up.
    static func isBig(_ moment: ActivityMoment) -> Bool {
        moment.entries.contains { entry in
            switch entry.kind {
            case .raid, .charity: true
            case .giftBomb: entry.amount >= 5
            case .cheer: entry.amount >= 1_000
            case .subscription, .resubscription: entry.tier == 3
            default: false
            }
        }
    }

    static func sectionTitle(_ section: ActivitySection, now: Date) -> String {
        switch section.kind {
        case .live:
            return String(localized: "Live Now", comment: "Studio activity, the section for the stream in progress")
        case .stream(let start, _):
            if Calendar.current.isDateInToday(start) {
                return String(localized: "Today's Stream", comment: "Studio activity, section title")
            }
            if Calendar.current.isDateInYesterday(start) {
                return String(localized: "Yesterday's Stream", comment: "Studio activity, section title")
            }
            return start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().atLineStart)
        case .offStream(let day):
            let date = Calendar.current.isDateInToday(day)
                ? String(localized: "Today", comment: "Studio activity, day")
                : Calendar.current.isDateInYesterday(day)
                    ? String(localized: "Yesterday", comment: "Studio activity, day")
                    : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().atLineStart)
            return String(localized: "\(date), Off Stream", comment: "Studio activity, a day without a stream")
        }
    }

    static func sectionSubtitle(_ section: ActivitySection, now: Date) -> String? {
        switch section.kind {
        case .live(let start):
            String(localized: "Started \(start.formatted(date: .omitted, time: .shortened)), \(StudioFormat.duration(now.timeIntervalSince(start))) in", comment: "Studio activity, the live section's subtitle")
        case .stream(let start, let end):
            String(localized: "\(start.formatted(date: .omitted, time: .shortened)) for \(StudioFormat.duration(end.timeIntervalSince(start)))", comment: "Studio activity, a past stream's start and length")
        case .offStream:
            nil
        }
    }

    /// A section's totals as one line: "+12 followers · 3 subs · 10 gifted · 750 bits · 1 raid".
    static func totals(_ totals: ActivityTotals) -> String {
        var parts: [String] = []
        if totals.follows == 1 { parts.append(String(localized: "+1 follower", comment: "Studio activity totals")) }
        if totals.follows > 1 { parts.append(String(localized: "+\(totals.follows) followers", comment: "Studio activity totals")) }
        if totals.subs == 1 { parts.append(String(localized: "1 sub", comment: "Studio activity totals")) }
        if totals.subs > 1 { parts.append(String(localized: "\(totals.subs) subs", comment: "Studio activity totals")) }
        if totals.gifted > 0 { parts.append(String(localized: "\(totals.gifted) gifted", comment: "Studio activity totals")) }
        if totals.bits > 0 { parts.append(String(localized: "\(totals.bits.formatted()) bits", comment: "Studio activity totals")) }
        if totals.raids == 1 { parts.append(String(localized: "a raid of \(totals.raiders.formatted())", comment: "Studio activity totals, one raid and its viewers")) }
        if totals.raids > 1 { parts.append(String(localized: "\(totals.raids) raids, \(totals.raiders.formatted()) viewers", comment: "Studio activity totals")) }
        if totals.redemptions == 1 { parts.append(String(localized: "1 redemption", comment: "Studio activity totals")) }
        if totals.redemptions > 1 { parts.append(String(localized: "\(totals.redemptions) redemptions", comment: "Studio activity totals")) }
        return parts.dotted
    }

    static func filterTitle(_ filter: ActivityFilter, toThank: Int) -> String {
        switch filter {
        case .all: String(localized: "All", comment: "Studio activity filter")
        case .toThank: toThank > 0 ? String(localized: "To Thank \(toThank)", comment: "Studio activity filter with how many") : String(localized: "To Thank", comment: "Studio activity filter")
        case .follows: String(localized: "Follows", comment: "Studio activity filter")
        case .subs: String(localized: "Subs", comment: "Studio activity filter")
        case .gifts: String(localized: "Gifts", comment: "Studio activity filter")
        case .bits: String(localized: "Bits", comment: "Studio activity filter")
        case .raids: String(localized: "Raids", comment: "Studio activity filter")
        case .points: String(localized: "Points", comment: "Studio activity filter")
        }
    }

    /// The message a thank-you in chat starts from, which the streamer can change before it goes.
    static func thanks(for entries: [ActivityEntry]) -> String {
        let people = orderedPeople(entries)
        guard people.count == 1, let person = people.first else {
            return thanksToMany(people.map(\.handle))
        }
        let gifts = ListFormatter.localizedString(byJoining: person.entries.map(gift))
        return String(localized: "Thank you \(person.handle) for \(gifts)! 💜", comment: "Studio activity, a thank-you sent to chat")
    }

    private static func thanksToMany(_ handles: [String]) -> String {
        var shown: [String] = []
        var length = 0
        for handle in handles {
            guard length + handle.count < 360 else { break }
            shown.append(handle)
            length += handle.count + 2
        }
        let rest = handles.count - shown.count
        let list = rest > 0
            ? String(localized: "\(shown.joined(separator: ", ")) and \(rest) more", comment: "Studio activity, names in a thank-you to many")
            : ListFormatter.localizedString(byJoining: shown)
        return String(localized: "Thank you \(list) for the support! 💜", comment: "Studio activity, a thank-you to several people sent to chat")
    }

    private struct Person {
        let handle: String
        var entries: [ActivityEntry]
    }

    private static func orderedPeople(_ entries: [ActivityEntry]) -> [Person] {
        var people: [Person] = []
        for entry in entries.sorted(by: { $0.at < $1.at }) {
            let handle = entry.userLogin.map { "@\($0)" } ?? (entry.userName.isEmpty ? String(localized: "our anonymous gifter", comment: "Studio activity, how \"Thank you …!\" names an anonymous gifter, in the case that sentence needs") : "@\(entry.userName)")
            if let index = people.firstIndex(where: { $0.handle == handle }) {
                people[index].entries.append(entry)
            } else {
                people.append(Person(handle: handle, entries: [entry]))
            }
        }
        return people
    }

    private static func gift(_ entry: ActivityEntry) -> String {
        switch entry.kind {
        case .follow: String(localized: "the follow", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .subscription: String(localized: "the sub", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .resubscription: String(localized: "\(entry.amount) months", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .giftedSub: String(localized: "the gifted sub", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .giftBomb:
            entry.amount == 1
                ? String(localized: "the gifted sub", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
                : String(localized: "the \(entry.amount) gifted subs", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .cheer, .powerUp: String(localized: "the \(entry.amount.formatted()) bits", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .raid: String(localized: "the raid", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .redemption: String(localized: "redeeming \(entry.detail)", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        case .charity: String(localized: "the donation to \(entry.detail)", comment: "Studio activity, what is thanked in \"Thank you … for …!\"; it carries the preposition or case that sentence needs")
        }
    }
}

/// The colors and chat font the activity page wears: Studio's own, a Founding Member's chosen look, or a look being
/// tried on for this visit (D60).
struct ActivityLook: Equatable {
    let background: UIColor
    let surface: UIColor
    let raised: UIColor
    let accent: UIColor
    let font: SupporterChatFont
    let isDressed: Bool

    static let studio = ActivityLook(background: StudioPalette.background, surface: StudioPalette.panel, raised: StudioPalette.raised, accent: StudioPalette.emberLight, font: .standard, isDressed: false)

    @MainActor
    static func current() -> ActivityLook {
        if SupporterStore.shared.isSupporter {
            let store = SupporterStore.shared
            return dressed(theme: store.theme, accent: store.accent, font: store.choice.chatFont)
        }
        if let worn = LookTasteStore.shared.worn {
            return dressed(theme: worn.theme, accent: worn.accent, font: worn.chatFont)
        }
        return .studio
    }

    private static func dressed(theme: SupporterTheme, accent: SupporterAccent, font: SupporterChatFont) -> ActivityLook {
        guard theme != .standard else {
            return ActivityLook(background: StudioPalette.background, surface: StudioPalette.panel, raised: StudioPalette.raised, accent: accent.color, font: font, isDressed: true)
        }
        let palette = theme.palette(dark: true)
        return ActivityLook(background: palette.background, surface: palette.surface, raised: palette.surfaceElevated, accent: accent.color, font: font, isDressed: true)
    }

    func messageFont(_ size: CGFloat) -> UIFont {
        UIFontMetrics(forTextStyle: .subheadline).scaledFont(for: font.font(ofSize: size), maximumPointSize: size * 1.6)
    }
}

/// Who among a channel's people is a Founding Member of Embr, and the look they chose.
enum ActivityMembers {
    static func look(for userID: String?, isSample: Bool) -> SupporterDirectory.Look? {
        guard let userID, !userID.isEmpty else { return nil }
        if isSample { return StudioSample.members[userID] }
        return SupporterDirectory.shared.look(for: userID)
    }
}
