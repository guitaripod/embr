import Combine
import Foundation
import EmbrCore
import MidgarCore

/// The style each chat in the Chats tab wears, by channel, kept on this device. Everyone keeps a text size and spacing
/// per chat; a Founding Member keeps the looks too. Anyone else can try any look on while the style sheet is open, and
/// wear one in one chat a day until they leave the Chats tab (D64), the way a Founding Member look is worn for one
/// stream (D60).
@MainActor
final class ChatStyleStore {
    static let shared = ChatStyleStore()

    enum Taste: Equatable {
        case available
        case wearing(channelID: String, style: ChatStyle)
        case spent
        case member
    }

    /// Told the channel whose chat changed its look, or nil when every chat may have, as when membership changes.
    let changes = PassthroughSubject<String?, Never>()

    private var saved: [String: ChatStyle]
    private var tried: [String: ChatStyle]
    private var keepOnPurchase: [String: ChatStyle]
    private var tryingOn: [String: ChatStyle] = [:]
    private var worn: (channelID: String, style: ChatStyle)?
    private var wasMember: Bool
    private var posed = false
    private let defaults: UserDefaults
    private let days: TasteDayStore
    private let isMember: @MainActor () -> Bool
    private let now: () -> Date
    private var cancellables = Set<AnyCancellable>()

    private static let savedKey = "chats.styles"
    private static let triedKey = "chats.styles.tried"
    private static let keepKey = "chats.styles.keepOnPurchase"

    init(
        defaults: UserDefaults = .standard,
        days: TasteDayStore = .live("chatstyle"),
        isMember: @escaping @MainActor () -> Bool = { SupporterStore.shared.isSupporter },
        memberChanges: AnyPublisher<Void, Never> = SupporterStore.shared.changes.eraseToAnyPublisher(),
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.days = days
        self.isMember = isMember
        self.now = now
        saved = Self.read(Self.savedKey, from: defaults)
        tried = Self.read(Self.triedKey, from: defaults)
        keepOnPurchase = Self.read(Self.keepKey, from: defaults)
        wasMember = isMember()
        memberChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.membershipMayHaveChanged() }
            .store(in: &cancellables)
        if wasMember { adoptKeptStyles() }
    }

    /// What the chat shows now, nil for a chat drawn like every other: a look being tried on, else the look worn today,
    /// else what was saved, its looks only for a Founding Member.
    func style(for channelID: String) -> ChatStyle? {
        let stored = saved[channelID] ?? .plain
        let shown: ChatStyle
        if let trying = tryingOn[channelID] {
            shown = trying
        } else if !isMember(), let worn, worn.channelID == channelID {
            shown = Self.merge(looks: worn.style, free: stored)
        } else {
            shown = isMember() ? stored : stored.freeParts
        }
        return shown == .plain ? nil : shown
    }

    /// What the style sheet opens on: the look worn today, or the one last tried on here, over the chat's saved text
    /// size and spacing; for a member, what they keep.
    func startingStyle(for channelID: String) -> ChatStyle {
        let stored = saved[channelID] ?? .plain
        if isMember() { return stored }
        if let worn, worn.channelID == channelID { return Self.merge(looks: worn.style, free: stored) }
        if let last = tried[channelID] { return Self.merge(looks: last, free: stored) }
        return stored.freeParts
    }

    var taste: Taste {
        if isMember() { return .member }
        if let worn { return .wearing(channelID: worn.channelID, style: worn.style) }
        return days.isAvailable(now: now()) ? .available : .spent
    }

    /// The template of the look worn today in this chat, for the pill that offers to keep it.
    func wornTemplate(in channelID: String) -> ChatStyle? {
        guard !isMember(), let worn, worn.channelID == channelID else { return nil }
        return worn.style
    }

    /// Shows a look on the chat while the style sheet is open, or nil to stop.
    func tryOn(_ style: ChatStyle?, for channelID: String) {
        guard tryingOn[channelID] != style else { return }
        tryingOn[channelID] = style
        changes.send(channelID)
    }

    /// Keeps the chat's style: all of it for a member; for anyone else its text size and spacing, with its looks
    /// remembered so the sheet opens on them next time.
    func save(_ style: ChatStyle, for channelID: String) {
        if isMember() {
            saved[channelID] = style == .plain ? nil : style
        } else {
            let free = style.freeParts
            saved[channelID] = free == .plain ? nil : free
            tried[channelID] = style.hasLooks ? style : nil
            if let worn, worn.channelID == channelID, style.hasLooks, style != worn.style {
                self.worn = (channelID, style)
            }
        }
        persist()
        changes.send(channelID)
    }

    /// Puts a look on one chat until the viewer leaves the Chats tab, and spends today's taste.
    @discardableResult
    func wear(_ style: ChatStyle, on channelID: String) -> Bool {
        guard taste == .available, style.hasLooks else { return false }
        worn = (channelID, style)
        days.save(HyperTasteDay(now()))
        tried[channelID] = style
        persist()
        MidgarLog.info("chat style taste worn: \(style.template ?? "custom")", category: .chat)
        changes.send(channelID)
        return true
    }

    /// Folds today's look back as the viewer leaves the Chats tab or closes the chat it was worn in.
    func endVisit(closing channelID: String? = nil) {
        guard let worn, channelID == nil || channelID == worn.channelID else { return }
        self.worn = nil
        MidgarLog.info("chat style taste folded back", category: .chat)
        changes.send(worn.channelID)
    }

    /// Remembers the look a purchase is for, so it is kept once the purchase lands, even after an Ask to Buy approval.
    func keep(_ style: ChatStyle?, onPurchaseFor channelID: String) {
        keepOnPurchase[channelID] = style
        persist()
    }

    private func membershipMayHaveChanged() {
        let member = isMember()
        guard member != wasMember else { return }
        wasMember = member
        if member { adoptKeptStyles() }
        changes.send(nil)
    }

    /// Saves the looks bought for, now that the purchase is in.
    private func adoptKeptStyles() {
        guard !keepOnPurchase.isEmpty else { return }
        for (channelID, style) in keepOnPurchase {
            saved[channelID] = Self.merge(looks: style, free: saved[channelID] ?? .plain)
            tried[channelID] = nil
        }
        keepOnPurchase = [:]
        worn = nil
        persist()
    }

    private static func merge(looks: ChatStyle, free: ChatStyle) -> ChatStyle {
        var merged = looks
        merged.textScale = free.textScale
        merged.density = free.density
        return merged
    }

    private func persist() {
        guard !posed else { return }
        defaults.set(try? JSONEncoder().encode(saved), forKey: Self.savedKey)
        defaults.set(try? JSONEncoder().encode(tried), forKey: Self.triedKey)
        defaults.set(try? JSONEncoder().encode(keepOnPurchase), forKey: Self.keepKey)
    }

    private static func read(_ key: String, from defaults: UserDefaults) -> [String: ChatStyle] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: ChatStyle].self, from: $0) } ?? [:]
    }

    #if DEBUG
    /// Styles chats in memory only, for screenshots: nothing is written while posed.
    func poseForScreenshots(_ styles: [String: ChatStyle], worn wornStyle: (String, ChatStyle)? = nil) {
        posed = true
        saved = styles
        worn = wornStyle.map { ($0.0, $0.1) }
        changes.send(nil)
    }
    #endif
}
