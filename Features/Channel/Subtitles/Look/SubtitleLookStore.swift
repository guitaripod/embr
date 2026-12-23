import Combine
import Foundation
import EmbrCore
import MidgarCore

/// The look of the subtitles, and of the mark a chat message gets when the streamer reads it aloud (D73). Everyone has
/// the standard look, in any size and at either end of the picture; a Founding Member keeps one of their own. Anyone
/// else can try any look on while its sheet is open, on the stream behind it too, and wear it for one stream a day, as
/// every Founding Member look is worn (D60).
@MainActor
final class SubtitleLookStore {
    static let shared = SubtitleLookStore()

    enum Taste: Equatable {
        case available
        case ready(SubtitleLook)
        case wearing(SubtitleLook)
        case spent
        case member
    }

    /// Today's look and the player it is worn on, which takes it along when it goes.
    private struct Worn {
        let look: SubtitleLook
        weak var visit: AnyObject?
    }

    let changes = PassthroughSubject<Void, Never>()

    private var saved: SubtitleLook
    private var tried: SubtitleLook?
    private var keepOnPurchase: SubtitleLook?
    private var tryingOn: SubtitleLook?
    private var chosen: SubtitleLook?
    private var worn: Worn?
    private var wasMember: Bool
    private var posed: SubtitleLook?
    private let defaults: UserDefaults
    private let days: TasteDayStore
    private let isMember: @MainActor () -> Bool
    private let now: () -> Date
    private var cancellables = Set<AnyCancellable>()

    private static let savedKey = "subtitles.look"
    private static let triedKey = "subtitles.look.tried"
    private static let keepKey = "subtitles.look.keepOnPurchase"

    init(
        defaults: UserDefaults = .standard,
        days: TasteDayStore = .live("subtitles"),
        isMember: @escaping @MainActor () -> Bool = { SupporterStore.shared.isSupporter },
        memberChanges: AnyPublisher<Void, Never> = SupporterStore.shared.changes.eraseToAnyPublisher(),
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.days = days
        self.isMember = isMember
        self.now = now
        saved = Self.read(Self.savedKey, from: defaults) ?? .standard
        tried = Self.read(Self.triedKey, from: defaults)
        keepOnPurchase = Self.read(Self.keepKey, from: defaults)
        wasMember = isMember()
        memberChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.membershipMayHaveChanged() }
            .store(in: &cancellables)
        if wasMember { adoptKeptLook() }
    }

    /// The look a player shows: the one being tried on, a member's own, the one worn on it today, or the standard one.
    func look(for visit: AnyObject?) -> SubtitleLook {
        if let tryingOn { return tryingOn }
        if let posed { return posed }
        if isMember() { return saved }
        if let worn, let visit, worn.visit === visit { return worn.look }
        return .standard
    }

    /// What the look sheet opens on: a member's own; for anyone else the one worn or picked today, else the one they
    /// last tried, else the standard one.
    var startingLook: SubtitleLook {
        if let posed { return posed }
        if isMember() { return saved }
        return wornLook ?? chosen ?? tried ?? .standard
    }

    var taste: Taste {
        if isMember() { return .member }
        if let wornLook { return .wearing(wornLook) }
        if let chosen { return .ready(chosen) }
        return days.isAvailable(now: now()) ? .available : .spent
    }

    private var wornLook: SubtitleLook? {
        worn?.visit == nil ? nil : worn?.look
    }

    /// Shows a look everywhere while its sheet is open; nil puts back what was there.
    func tryOn(_ look: SubtitleLook?) {
        guard look != tryingOn else { return }
        tryingOn = look
        changes.send()
    }

    /// Keeps the look: a member's for good; anyone else's is remembered so the sheet opens on it next time.
    func save(_ look: SubtitleLook) {
        if isMember() {
            saved = look
        } else {
            tried = look.isStandard ? nil : look
        }
        persist()
        changes.send()
    }

    /// Wears `look` for one stream today: on `visit` now when the sheet was opened over a player, else on the next
    /// one whose subtitles are read. The day is spent once it is worn.
    @discardableResult
    func wear(_ look: SubtitleLook, on visit: AnyObject?) -> Bool {
        switch taste {
        case .available, .ready: break
        case .wearing, .spent, .member: return false
        }
        guard !look.isStandard else { return false }
        tried = look
        persist()
        guard let visit else {
            chosen = look
            MidgarLog.info("subtitle look taste chosen: \(look.logName)", category: .listening)
            changes.send()
            return true
        }
        begin(look, on: visit)
        return true
    }

    /// Puts a look picked in Settings on the player whose first line is on the picture.
    func visitBegan(_ visit: AnyObject) {
        guard let chosen, wornLook == nil, !isMember() else { return }
        begin(chosen, on: visit)
    }

    /// Remembers the look a purchase is for, so it is kept once the purchase lands, even after an Ask to Buy approval.
    func keep(onPurchase look: SubtitleLook?) {
        keepOnPurchase = look
        persist()
    }

    private func begin(_ look: SubtitleLook, on visit: AnyObject) {
        chosen = nil
        worn = Worn(look: look, visit: visit)
        if posed == nil { days.save(HyperTasteDay(now())) }
        MidgarLog.info("subtitle look taste worn: \(look.logName)", category: .listening)
        changes.send()
    }

    private func membershipMayHaveChanged() {
        let member = isMember()
        guard member != wasMember else { return }
        wasMember = member
        if member { adoptKeptLook() }
        changes.send()
    }

    /// Keeps the look bought for, now that the purchase is in.
    private func adoptKeptLook() {
        guard let keepOnPurchase else { return }
        saved = keepOnPurchase
        self.keepOnPurchase = nil
        tried = nil
        worn = nil
        chosen = nil
        persist()
    }

    private func persist() {
        guard posed == nil else { return }
        Self.write(saved == .standard ? nil : saved, Self.savedKey, to: defaults)
        Self.write(tried, Self.triedKey, to: defaults)
        Self.write(keepOnPurchase, Self.keepKey, to: defaults)
    }

    private static func write(_ look: SubtitleLook?, _ key: String, to defaults: UserDefaults) {
        if let look, let data = try? JSONEncoder().encode(look) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func read(_ key: String, from defaults: UserDefaults) -> SubtitleLook? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(SubtitleLook.self, from: $0) }
    }

    #if DEBUG
    /// Shows `look` on every player in memory only, for screenshots.
    func poseForScreenshots(_ look: SubtitleLook) {
        posed = look
        changes.send()
    }
    #endif
}

extension SubtitleLook {
    var logName: String { template ?? "custom" }
}
