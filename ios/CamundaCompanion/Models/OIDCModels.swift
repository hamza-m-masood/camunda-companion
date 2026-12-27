import Foundation

struct OIDCDiscovery: Decodable {
    let issuer: String
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let jwksURI: String?
    let revocationEndpoint: String?
    let endSessionEndpoint: String?
    let userinfoEndpoint: String?

    private enum CodingKeys: String, CodingKey {
        case issuer
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case jwksURI = "jwks_uri"
        case revocationEndpoint = "revocation_endpoint"
        case endSessionEndpoint = "end_session_endpoint"
        case userinfoEndpoint = "userinfo_endpoint"
    }
}

struct OIDCTokenResponse: Decodable {
    let accessToken: String
    let tokenType: String?
    let expiresIn: Int?
    let refreshToken: String?
    let idToken: String?
    let scope: String?

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case refreshToken = "refresh_token"
        case idToken = "id_token"
        case scope
    }
}

/// Tokens persisted in the Keychain for the signed-in account.
struct OIDCTokens: Equatable {
    var accessToken: String
    var refreshToken: String?
    var idToken: String?
    var expiry: Date?
}

/// Display-only view of the signed-in identity, decoded from the ID token payload.
struct OIDCAccount: Equatable {
    let subject: String
    let displayName: String?
    let email: String?
    let username: String?

    var label: String {
        if let displayName, !displayName.isEmpty { return displayName }
        if let email, !email.isEmpty { return email }
        if let username, !username.isEmpty { return username }
        return subject
    }
}

struct IDTokenClaims: Decodable {
    let sub: String?
    let name: String?
    let email: String?
    let preferredUsername: String?
    let nonce: String?

    private enum CodingKeys: String, CodingKey {
        case sub, name, email, nonce
        case preferredUsername = "preferred_username"
    }
}

// MARK: - JWT helpers

extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

extension String {
    /// Decodes the payload of a JWT. The signature is not verified here — the token
    /// arrives over TLS directly from the token endpoint and is only used for display.
    func jwtPayload() -> Data? {
        let parts = split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var segment = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while segment.count % 4 != 0 { segment += "=" }
        return Data(base64Encoded: segment)
    }
}
