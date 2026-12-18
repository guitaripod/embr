import Foundation
import EmbrCore
import MidgarCore
import Security

/// Where a taste's day is kept: the Keychain (this device only, so it survives a reinstall) and defaults. Either copy
/// remembering today spends it.
nonisolated struct TasteDayStore: Sendable {
    private let name: String
    private let defaultsSuite: String?
    private let usesKeychain: Bool

    static func live(_ name: String) -> TasteDayStore {
        TasteDayStore(name: name, defaultsSuite: nil, usesKeychain: true)
    }

    static func local(_ name: String, suite: String) -> TasteDayStore {
        TasteDayStore(name: name, defaultsSuite: suite, usesKeychain: false)
    }

    private var defaults: UserDefaults {
        defaultsSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private var defaultsKey: String { "taste.\(name).day" }

    func spentDays() -> [HyperTasteDay] {
        [usesKeychain ? keychainDay() : nil, defaults.string(forKey: defaultsKey)]
            .compactMap { $0 }
            .map(HyperTasteDay.init(key:))
    }

    func isAvailable(now: Date) -> Bool {
        HyperTasteDay.isAvailable(spent: spentDays(), now: now)
    }

    func save(_ day: HyperTasteDay) {
        defaults.set(day.key, forKey: defaultsKey)
        if usesKeychain { writeKeychainDay(day.key) }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.guitaripod.embr.taste.\(name)",
            kSecAttrAccount as String: "day",
        ]
    }

    private func keychainDay() -> String? {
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
    private func writeKeychainDay(_ key: String) {
        let data = Data(key.utf8)
        let update = SecItemUpdate(baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard update == errSecItemNotFound else {
            if update != errSecSuccess { MidgarLog.notice("\(name) taste day not updated in the keychain: \(update)", category: .supporter) }
            return
        }
        var query = baseQuery
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(query as CFDictionary, nil)
        if status != errSecSuccess {
            MidgarLog.notice("\(name) taste day not written to the keychain: \(status)", category: .supporter)
        }
    }
}
