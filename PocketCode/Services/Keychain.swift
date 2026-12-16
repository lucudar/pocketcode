import Foundation
import Security

/// Secrets storage. Falls back to UserDefaults when the keychain is unavailable
/// (some sideloading setups strip keychain entitlements).
enum Keychain {
    private static let service = "com.pocketcode.app"

    private static func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    static func set(_ value: String?, for key: String) {
        let query = baseQuery(key)
        SecItemDelete(query as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "kc.fallback.\(key)")
        guard let value, !value.isEmpty else { return }

        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "kc.fallback.\(key)")
        }
    }

    static func get(_ key: String) -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
           let data = out as? Data,
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        return UserDefaults.standard.string(forKey: "kc.fallback.\(key)")
    }
}
