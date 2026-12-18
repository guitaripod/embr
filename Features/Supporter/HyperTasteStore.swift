import Combine
import Foundation
import EmbrCore
import MidgarCore
import Security

/// The one stream a day anyone can try Hyper Low Latency on (D60). The taste starts when the viewer asks for it on a
/// stream, is spent once that stream really plays in Hyper, and ends when the viewer leaves the stream. The day it was
/// spent is kept in the Keychain, which survives a reinstall, and in defaults; either one remembering today spends it.
@MainActor
final class HyperTasteStore {
    static let shared = HyperTasteStore()

    enum State: Equatable {
        case available
        case tasting(login: String)
        case spent
        case member
    }

    let changes = PassthroughSubject<Void, Never>()

    private(set) var tastingLogin: String?
    private let days: HyperTasteDayStore
    private let supporter: SupporterStore
    private let now: () -> Date

    init(days: HyperTasteDayStore = .live(), supporter: SupporterStore = .shared, now: @escaping () -> Date = Date.init) {
        self.days = days
        self.supporter = supporter
        self.now = now
    }

    var state: State {
        if supporter.isSupporter { return .member }
        if let tastingLogin { return .tasting(login: tastingLogin) }
        #if DEBUG
        if let posedSpent { return posedSpent ? .spent : .available }
        #endif
        return HyperTasteDay.isAvailable(spent: days.spentDays(), now: now()) ? .available : .spent
    }

    #if DEBUG
    private var posedSpent: Bool?

    /// Poses the taste for a screenshot without touching the stored day: `ready`, `spent`, or `tasting:<login>`.
    func poseForScreenshots(_ pose: String) {
        posedSpent = pose == "spent"
        if pose.hasPrefix("tasting:") { tastingLogin = String(pose.dropFirst("tasting:".count)) }
        changes.send()
    }
    #endif

    func isTasting(_ login: String) -> Bool {
        !supporter.isSupporter && tastingLogin == login
    }

    /// Starts the taste on this stream, if today's is still there.
    @discardableResult
    func start(on login: String) -> Bool {
        guard state == .available else { return false }
        tastingLogin = login
        MidgarLog.info("Hyper taste started on \(login)", category: .playback)
        changes.send()
        return true
    }

    /// Spends today's taste once the stream plays in Hyper, so a resolve that came back without Hyper costs nothing.
    func markPlaying(_ login: String) {
        guard tastingLogin == login else { return }
        let today = HyperTasteDay(now())
        guard !days.spentDays().contains(today) else { return }
        days.save(today)
        MidgarLog.info("Hyper taste spent for \(today.key)", category: .playback)
    }

    /// Ends the taste when its stream is left, or hands it back when the worker gave no Hyper link.
    func end(on login: String) {
        guard tastingLogin == login else { return }
        tastingLogin = nil
        changes.send()
    }
}

/// Where the taste's day is kept: the Keychain (this device only, added once a day) and defaults.
nonisolated struct HyperTasteDayStore: Sendable {
    private static let defaultsKey = "hyper.tasteDay"
    private static let keychainService = "com.guitaripod.embr.hyper.taste"
    private static let keychainAccount = "day"

    private let defaultsSuite: String?
    private let usesKeychain: Bool

    static func live() -> HyperTasteDayStore {
        HyperTasteDayStore(defaultsSuite: nil, usesKeychain: true)
    }

    static func local(suite: String) -> HyperTasteDayStore {
        HyperTasteDayStore(defaultsSuite: suite, usesKeychain: false)
    }

    private var defaults: UserDefaults {
        defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func spentDays() -> [HyperTasteDay] {
        [usesKeychain ? Self.keychainDay() : nil, defaults.string(forKey: Self.defaultsKey)]
            .compactMap { $0 }
            .map(HyperTasteDay.init(key:))
    }

    func save(_ day: HyperTasteDay) {
        defaults.set(day.key, forKey: Self.defaultsKey)
        if usesKeychain { Self.writeKeychainDay(day.key) }
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
    }

    private static func keychainDay() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Moves the stored day forward, or adds it the first time.
    private static func writeKeychainDay(_ key: String) {
        let data = Data(key.utf8)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard update == errSecItemNotFound else {
            if update != errSecSuccess { MidgarLog.notice("Hyper taste day not updated in the keychain: \(update)", category: .playback) }
            return
        }
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess {
            MidgarLog.notice("Hyper taste day not written to the keychain: \(status)", category: .playback)
        }
    }
}
