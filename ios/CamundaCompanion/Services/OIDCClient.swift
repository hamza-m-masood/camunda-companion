import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

enum OIDCError: LocalizedError {
    case invalidIssuer
    case discovery(String)
    case cancelled
    case invalidResponse
    case stateMismatch
    case tokenExchange(String)

    var errorDescription: String? {
        switch self {
        case .invalidIssuer:
            return "The issuer URL is not valid."
        case .discovery(let detail):
            return "OIDC discovery failed: \(detail)"
        case .cancelled:
            return "Sign-in was cancelled."
        case .invalidResponse:
            return "The identity provider returned an unexpected response."
        case .stateMismatch:
            return "The authorization response did not match the original request (state/nonce)."
        case .tokenExchange(let detail):
            return "Token request failed: \(detail)"
        }
    }
}

/// Authorization-code + PKCE (S256) client for any OIDC provider.
/// This is a public client: no client secret ever touches the device.
final class OIDCClient: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let redirectURI = "camundacompanion://callback"

    private var webSession: ASWebAuthenticationSession?

    // MARK: - Discovery

    func discover(issuer: URL) async throws -> OIDCDiscovery {
        var base = issuer.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/.well-known/openid-configuration") else {
            throw OIDCError.invalidIssuer
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OIDCError.discovery("HTTP error fetching discovery document")
        }
        let discovery = try JSONDecoder().decode(OIDCDiscovery.self, from: data)
        let advertised = discovery.issuer.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if advertised != base {
            throw OIDCError.discovery("issuer \(discovery.issuer) does not match \(base)")
        }
        return discovery
    }

    // MARK: - Authorization code + PKCE

    func authorize(discovery: OIDCDiscovery, clientID: String, scopes: String) async throws -> OIDCTokenResponse {
        let verifier = PKCE.codeVerifier()
        let challenge = PKCE.codeChallenge(for: verifier)
        let state = PKCE.randomURLSafe(byteCount: 24)
        let nonce = PKCE.randomURLSafe(byteCount: 24)

        guard var components = URLComponents(string: discovery.authorizationEndpoint) else {
            throw OIDCError.invalidResponse
        }
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "scope", value: scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256")
        ]
        guard let authURL = components.url else { throw OIDCError.invalidResponse }

        let callback = try await startWebSession(url: authURL, callbackScheme: "camundacompanion")
        guard let callbackComponents = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              let items = callbackComponents.queryItems else {
            throw OIDCError.invalidResponse
        }
        if let error = items.first(where: { $0.name == "error" })?.value {
            let description = items.first(where: { $0.name == "error_description" })?.value ?? ""
            throw OIDCError.tokenExchange("\(error) \(description)".trimmingCharacters(in: .whitespaces))
        }
        guard items.first(where: { $0.name == "state" })?.value == state else {
            throw OIDCError.stateMismatch
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw OIDCError.invalidResponse
        }

        let tokens = try await exchangeCode(code: code, verifier: verifier, discovery: discovery, clientID: clientID)

        if let idToken = tokens.idToken,
           let payload = idToken.jwtPayload(),
           let claims = try? JSONDecoder().decode(IDTokenClaims.self, from: payload),
           let returnedNonce = claims.nonce, returnedNonce != nonce {
            throw OIDCError.stateMismatch
        }
        return tokens
    }

    func refresh(refreshToken: String, discovery: OIDCDiscovery, clientID: String) async throws -> OIDCTokenResponse {
        try await tokenRequest(urlString: discovery.tokenEndpoint, params: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": clientID
        ])
    }

    func revoke(token: String, tokenTypeHint: String, discovery: OIDCDiscovery, clientID: String) async {
        guard let endpoint = discovery.revocationEndpoint, let url = URL(string: endpoint) else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formBody([
            "token": token,
            "token_type_hint": tokenTypeHint,
            "client_id": clientID
        ])
        _ = try? await URLSession.shared.data(for: request)
    }

    static func account(from idToken: String) -> OIDCAccount? {
        guard let payload = idToken.jwtPayload(),
              let claims = try? JSONDecoder().decode(IDTokenClaims.self, from: payload) else {
            return nil
        }
        return OIDCAccount(
            subject: claims.sub ?? "",
            displayName: claims.name,
            email: claims.email,
            username: claims.preferredUsername
        )
    }

    // MARK: - Token endpoint

    private func exchangeCode(code: String, verifier: String, discovery: OIDCDiscovery, clientID: String) async throws -> OIDCTokenResponse {
        try await tokenRequest(urlString: discovery.tokenEndpoint, params: [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirectURI,
            "client_id": clientID,
            "code_verifier": verifier
        ])
    }

    private func tokenRequest(urlString: String, params: [String: String]) async throws -> OIDCTokenResponse {
        guard let url = URL(string: urlString) else { throw OIDCError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Self.formBody(params)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw OIDCError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw OIDCError.tokenExchange("HTTP \(http.statusCode) \(body.prefix(300))")
        }
        return try JSONDecoder().decode(OIDCTokenResponse.self, from: data)
    }

    static func formBody(_ params: [String: String]) -> Data? {
        var components = URLComponents()
        components.queryItems = params
            .sorted { $0.key < $1.key }
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.percentEncodedQuery?.data(using: .utf8)
    }

    // MARK: - Web session

    private func startWebSession(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                if let error {
                    let nsError = error as NSError
                    if nsError.domain == ASWebAuthenticationSessionErrorDomain,
                       nsError.code == ASWebAuthenticationSessionError.Code.canceledLogin.rawValue {
                        continuation.resume(throwing: OIDCError.cancelled)
                    } else {
                        continuation.resume(throwing: error)
                    }
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: OIDCError.invalidResponse)
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.webSession = session
            if !session.start() {
                continuation.resume(throwing: OIDCError.invalidResponse)
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}

enum PKCE {
    static func randomURLSafe(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).base64URLEncodedString()
    }

    static func codeVerifier() -> String {
        randomURLSafe(byteCount: 32)
    }

    static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64URLEncodedString()
    }
}
