import Combine
import Foundation
import EmbrCore
import MidgarCore

/// The beam along the foot of a stream's chat (D68). Everyone has the standard one and can turn it off; a Founding
/// Member keeps a beam of their own. Anyone else can try any beam on in its sheet and wear it for one stream a day,
/// the way a Founding Member look is worn for one channel visit (D60).
@MainActor
final class ChatBeamStore {
    static let shared = ChatBeamStore()

    enum Taste: Equatable {
        case available
        case ready(ChatBeam)
        case wearing(ChatBeam)
        case spent
        case member
    }

    let changes = PassthroughSubject<Void, Never>()

    private var saved: ChatBeam
    private var tried: ChatBeam?
    private var keepOnPurchase: ChatBeam?
    private var chosen: ChatBeam?
    private var worn: (beam: ChatBeam, visit: ObjectIdentifier)?
    private var wasMember: Bool
    private var posed = false
    private var posedAsOwn = false
    private let defaults: UserDefaults
    private let days: TasteDayStore
    private let isMember: @MainActor () -> Bool
    private let isOn: @MainActor () -> Bool
    private let now: () -> Date
    private var cancellables = Set<AnyCancellable>()

    private static let savedKey = "chat.beam"
    private static let triedKey = "chat.beam.tried"
    private static let keepKey = "chat.beam.keepOnPurchase"

    init(
        defaults: UserDefaults = .standard,
        days: TasteDayStore = .live("beam"),
        isMember: @escaping @MainActor () -> Bool = { SupporterStore.shared.isSupporter },
        memberChanges: AnyPublisher<Void, Never> = SupporterStore.shared.changes.eraseToAnyPublisher(),
        isOn: @escaping @MainActor () -> Bool = { SettingsStore.shared.current.chatBeamEnabled },
        settingChanges: AnyPublisher<Void, Never> = SettingsStore.shared.changes.map { _ in () }.eraseToAnyPublisher(),
        now: @escaping () -> Date = Date.init
    ) {
        self.defaults = defaults
        self.days = days
        self.isMember = isMember
        self.isOn = isOn
        self.now = now
        saved = Self.read(Self.savedKey, from: defaults) ?? .standard
        tried = Self.read(Self.triedKey, from: defaults)
        keepOnPurchase = Self.read(Self.keepKey, from: defaults)
        wasMember = isMember()
        memberChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.membershipMayHaveChanged() }
            .store(in: &cancellables)
        settingChanges
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.changes.send() }
            .store(in: &cancellables)
        if wasMember { adoptKeptBeam() }
    }

    var isEnabled: Bool { isOn() }

    /// The beam a channel visit shows: none while the beam is off, else the member's own, the one worn today on this
    /// visit, or the standard one.
    func beam(for visit: AnyObject?) -> ChatBeam? {
        guard isOn() else { return nil }
        if isMember() || posedAsOwn { return saved }
        if let worn, let visit, worn.visit == ObjectIdentifier(visit) { return worn.beam }
        return .standard
    }

    /// What the beam sheet opens on: a member's own beam; for anyone else the one worn or picked today, else the one
    /// they last tried, else the standard one.
    var startingBeam: ChatBeam {
        if isMember() { return saved }
        return worn?.beam ?? chosen ?? tried ?? .standard
    }

    var taste: Taste {
        if isMember() { return .member }
        if let worn { return .wearing(worn.beam) }
        if let chosen { return .ready(chosen) }
        return days.isAvailable(now: now()) ? .available : .spent
    }

    /// Keeps the beam: a member's for good; anyone else's is remembered so the sheet opens on it next time.
    func save(_ beam: ChatBeam) {
        if isMember() {
            saved = beam
        } else {
            tried = beam.isStandard ? nil : beam
        }
        persist()
        changes.send()
    }

    /// Wears `beam` for one stream today: on `visit` now when the sheet was opened from a channel page, else on the
    /// next one that opens. The day is spent once it is worn.
    @discardableResult
    func wear(_ beam: ChatBeam, on visit: AnyObject?) -> Bool {
        switch taste {
        case .available, .ready: break
        case .wearing, .spent, .member: return false
        }
        guard !beam.isStandard else { return false }
        tried = beam
        persist()
        guard let visit else {
            chosen = beam
            MidgarLog.info("chat beam taste chosen: \(beam.template ?? beam.form.rawValue)", category: .chat)
            changes.send()
            return true
        }
        chosen = nil
        begin(beam, on: visit)
        return true
    }

    /// Puts a beam picked from Settings on the channel page that just opened.
    func visitBegan(_ visit: AnyObject) {
        guard let chosen, worn == nil, !isMember() else { return }
        self.chosen = nil
        begin(chosen, on: visit)
    }

    /// Folds today's beam back as the stream it was worn on closes.
    func visitEnded(_ visit: AnyObject) {
        guard let worn, worn.visit == ObjectIdentifier(visit) else { return }
        self.worn = nil
        MidgarLog.info("chat beam taste folded back", category: .chat)
        changes.send()
    }

    /// Remembers the beam a purchase is for, so it is kept once the purchase lands, even after an Ask to Buy approval.
    func keep(onPurchase beam: ChatBeam?) {
        keepOnPurchase = beam
        persist()
    }

    private func begin(_ beam: ChatBeam, on visit: AnyObject) {
        worn = (beam, ObjectIdentifier(visit))
        if !posed { days.save(HyperTasteDay(now())) }
        MidgarLog.info("chat beam taste worn: \(beam.template ?? beam.form.rawValue)", category: .chat)
        changes.send()
    }

    private func membershipMayHaveChanged() {
        let member = isMember()
        guard member != wasMember else { return }
        wasMember = member
        if member { adoptKeptBeam() }
        changes.send()
    }

    /// Keeps the beam bought for, now that the purchase is in.
    private func adoptKeptBeam() {
        guard let keepOnPurchase else { return }
        saved = keepOnPurchase
        self.keepOnPurchase = nil
        tried = nil
        worn = nil
        chosen = nil
        persist()
    }

    private func persist() {
        guard !posed else { return }
        Self.write(saved == .standard ? nil : saved, Self.savedKey, to: defaults)
        Self.write(tried, Self.triedKey, to: defaults)
        Self.write(keepOnPurchase, Self.keepKey, to: defaults)
    }

    private static func write(_ beam: ChatBeam?, _ key: String, to defaults: UserDefaults) {
        if let beam, let data = try? JSONEncoder().encode(beam) {
            defaults.set(data, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func read(_ key: String, from defaults: UserDefaults) -> ChatBeam? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ChatBeam.self, from: $0) }
    }

    #if DEBUG
    /// Shows `beam` in memory only, for screenshots: as a member's own, or as today's taste worn on `visit`.
    func poseForScreenshots(_ beam: ChatBeam, wornOn visit: AnyObject? = nil) {
        posed = true
        if let visit {
            worn = (beam, ObjectIdentifier(visit))
        } else {
            saved = beam
            posedAsOwn = true
        }
        changes.send()
    }
    #endif
}
