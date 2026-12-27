import Foundation
import Security

enum KeychainAccount: String {
    case basicUsername
    case basicPassword
    case bearerToken
    case pushRelayToken
    case oidcAccessToken
    case oidcRefreshToken
    case oidcIDToken
    case oidcExpiry
}

struct KeychainStore {
    let service: String

    init(service: String = "dev.hamzamasood.camundacompanion") {
        self.service = service
    }

    func set(_ value: String, for account: KeychainAccount) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue
        ]
        SecItemDelete(baseQuery as CFDictionary)

        guard !value.isEmpty else { return }

        var attributes = baseQuery
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func get(_ account: KeychainAccount) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return ""
        }
        return value
    }

    func remove(_ account: KeychainAccount) {
        set("", for: account)
    }
}
