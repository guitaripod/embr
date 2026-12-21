import Foundation
import Security
import EmbrCore
import MidgarCore

/// Keeps Twitch's app token, which every Embr install shares and the worker hands out, in the Keychain until it
/// lapses, so a launch asks the worker for it about once in two months instead of once per launch.
nonisolated struct AppTokenStore: Sendable {
    nonisolated struct Kept: Codable, Sendable {
        let token: String
        let expiresAt: Date
    }

    var service = "com.guitaripod.embr.credentials"
    var account = "twitch-app"

    func load() -> Kept? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            if status != errSecItemNotFound { MidgarLog.notice("app token read failed: \(status)", category: .auth) }
            return nil
        }
        return try? JSONDecoder().decode(Kept.self, from: data)
    }

    func save(_ kept: Kept) {
        guard let data = try? JSONEncoder().encode(kept) else { return }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(baseQuery().merging(attributes) { _, new in new } as CFDictionary, nil)
            if added != errSecSuccess { MidgarLog.notice("app token add failed: \(added)", category: .auth) }
        } else if status != errSecSuccess {
            MidgarLog.notice("app token update failed: \(status)", category: .auth)
        }
    }

    func clear() {
        SecItemDelete(baseQuery() as CFDictionary)
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}
