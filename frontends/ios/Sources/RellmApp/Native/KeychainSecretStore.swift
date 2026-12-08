import Foundation
import Security

/// The account book (refresh tokens, Mastodon/Bluesky credentials) in the Keychain -- never in `UserDefaults` or a
/// file. One generic-password item. Readable after the first unlock (so a background refresh can run) and never
/// copied to another device or into a backup.
struct KeychainSecretStore: SecretStore {
    let service: String
    let account = "accounts"

    init(service: String = (Bundle.main.bundleIdentifier ?? "org.rellm.app") + ".accounts") { self.service = service }

    private var baseQuery: [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if targetEnvironment(macCatalyst)
            // A sandboxed Mac app uses the data-protection keychain, as iOS does.
            query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    struct KeychainError: Error { let status: OSStatus }

    func read() throws -> Data? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    func write(_ data: Data?) throws {
        guard let data else {
            let status = SecItemDelete(baseQuery as CFDictionary)
            if status != errSecSuccess && status != errSecItemNotFound { throw KeychainError(status: status) }
            return
        }
        let update = SecItemUpdate(
            baseQuery as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }
        var add = baseQuery
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status != errSecSuccess { throw KeychainError(status: status) }
    }
}
