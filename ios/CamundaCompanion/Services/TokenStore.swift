import Foundation

/// Keychain-backed storage for the OIDC token set.
struct TokenStore {
    private let keychain: KeychainStore
    private let formatter = ISO8601DateFormatter()

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

    func load() -> OIDCTokens? {
        let access = keychain.get(.oidcAccessToken)
        guard !access.isEmpty else { return nil }
        let refresh = keychain.get(.oidcRefreshToken)
        let id = keychain.get(.oidcIDToken)
        let expiryString = keychain.get(.oidcExpiry)
        return OIDCTokens(
            accessToken: access,
            refreshToken: refresh.isEmpty ? nil : refresh,
            idToken: id.isEmpty ? nil : id,
            expiry: expiryString.isEmpty ? nil : formatter.date(from: expiryString)
        )
    }

    func save(_ tokens: OIDCTokens) {
        keychain.set(tokens.accessToken, for: .oidcAccessToken)
        keychain.set(tokens.refreshToken ?? "", for: .oidcRefreshToken)
        keychain.set(tokens.idToken ?? "", for: .oidcIDToken)
        if let expiry = tokens.expiry {
            keychain.set(formatter.string(from: expiry), for: .oidcExpiry)
        } else {
            keychain.set("", for: .oidcExpiry)
        }
    }

    func clear() {
        keychain.remove(.oidcAccessToken)
        keychain.remove(.oidcRefreshToken)
        keychain.remove(.oidcIDToken)
        keychain.remove(.oidcExpiry)
    }
}
