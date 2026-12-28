import Foundation
import XCTest
@testable import CamundaCompanion

final class OIDCTests: XCTestCase {

    /// Base64URL of `{"alg":"none"}` — header of a hand-built unsigned JWT.
    private let unsignedHeader = "eyJhbGciOiJub25lIn0"

    // MARK: - Helpers

    private func urlSafeBase64(_ string: String) -> String {
        Data(string.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Builds an unsigned JWT: `header.payload.` so only the payload segment is decoded.
    private func makeToken(_ payloadJSON: String) -> String {
        unsignedHeader + "." + urlSafeBase64(payloadJSON) + "."
    }

    // MARK: - PKCE

    func testPKCEChallengeMatchesRFC7636AppendixB() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        XCTAssertEqual(PKCE.codeChallenge(for: verifier), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testCodeVerifierLengthCharsetAndUniqueness() {
        let first = PKCE.codeVerifier()
        let second = PKCE.codeVerifier()

        XCTAssertGreaterThanOrEqual(first.count, 43)
        XCTAssertLessThanOrEqual(first.count, 128)
        XCTAssertGreaterThanOrEqual(second.count, 43)
        XCTAssertLessThanOrEqual(second.count, 128)
        XCTAssertNotEqual(first, second)

        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        XCTAssertTrue(first.unicodeScalars.allSatisfy { allowed.contains($0) })
        XCTAssertTrue(second.unicodeScalars.allSatisfy { allowed.contains($0) })
    }

    func testCodeChallengeIsDeterministicAndURLSafe() {
        let verifier = PKCE.codeVerifier()
        let challenge = PKCE.codeChallenge(for: verifier)

        XCTAssertEqual(challenge, PKCE.codeChallenge(for: verifier))
        XCTAssertEqual(challenge.count, 43)
        XCTAssertFalse(challenge.contains("="))
        XCTAssertFalse(challenge.contains("+"))
        XCTAssertFalse(challenge.contains("/"))
    }

    // MARK: - JWT payload

    func testJWTPayloadDecodesMiddleSegment() throws {
        let payloadJSON = #"{"sub":"user-1","name":"Hamza Masood","email":"hamza@example.com","preferred_username":"hamza","nonce":"n-123"}"#
        let token = makeToken(payloadJSON)

        let payload = try XCTUnwrap(token.jwtPayload())
        let claims = try JSONDecoder().decode(IDTokenClaims.self, from: payload)
        XCTAssertEqual(claims.sub, "user-1")
        XCTAssertEqual(claims.name, "Hamza Masood")
        XCTAssertEqual(claims.email, "hamza@example.com")
        XCTAssertEqual(claims.preferredUsername, "hamza")
        XCTAssertEqual(claims.nonce, "n-123")

        // A token without the trailing dot (two segments) is also accepted.
        XCTAssertNotNil((unsignedHeader + "." + urlSafeBase64(payloadJSON)).jwtPayload())

        XCTAssertNil("not-a-jwt".jwtPayload())
        XCTAssertNil("".jwtPayload())
    }

    // MARK: - Account from ID token

    func testAccountDecodesAllClaims() throws {
        let token = makeToken(#"{"sub":"user-1","name":"Hamza Masood","email":"hamza@example.com","preferred_username":"hamza","nonce":"n-123"}"#)
        let account = try XCTUnwrap(OIDCClient.account(from: token))

        XCTAssertEqual(account.subject, "user-1")
        XCTAssertEqual(account.displayName, "Hamza Masood")
        XCTAssertEqual(account.email, "hamza@example.com")
        XCTAssertEqual(account.username, "hamza")
        XCTAssertEqual(account.label, "Hamza Masood")
    }

    func testAccountLabelFallbackOrder() throws {
        let withName = try XCTUnwrap(OIDCClient.account(from: makeToken(
            #"{"sub":"s","name":"Display Name","email":"e@example.com","preferred_username":"user"}"#
        )))
        XCTAssertEqual(withName.label, "Display Name")

        let withEmail = try XCTUnwrap(OIDCClient.account(from: makeToken(
            #"{"sub":"s","email":"e@example.com","preferred_username":"user"}"#
        )))
        XCTAssertEqual(withEmail.label, "e@example.com")

        let withUsername = try XCTUnwrap(OIDCClient.account(from: makeToken(
            #"{"sub":"s","preferred_username":"user"}"#
        )))
        XCTAssertEqual(withUsername.label, "user")

        let subjectOnly = try XCTUnwrap(OIDCClient.account(from: makeToken(#"{"sub":"s"}"#)))
        XCTAssertEqual(subjectOnly.label, "s")
        XCTAssertNil(subjectOnly.displayName)
        XCTAssertNil(subjectOnly.email)
        XCTAssertNil(subjectOnly.username)

        // An empty display name counts as absent and falls through to the email.
        let emptyName = try XCTUnwrap(OIDCClient.account(from: makeToken(
            #"{"sub":"s","name":"","email":"e@example.com"}"#
        )))
        XCTAssertEqual(emptyName.label, "e@example.com")
    }

    func testAccountWithNoClaimsFallsBackToSubject() throws {
        let account = try XCTUnwrap(OIDCClient.account(from: makeToken("{}")))
        XCTAssertEqual(account.subject, "")
        XCTAssertNil(account.displayName)
        XCTAssertNil(account.email)
        XCTAssertNil(account.username)
        XCTAssertEqual(account.label, "")
    }

    func testAccountReturnsNilForMalformedTokens() {
        XCTAssertNil(OIDCClient.account(from: ""))
        XCTAssertNil(OIDCClient.account(from: "not-a-jwt"))
        XCTAssertNil(OIDCClient.account(from: unsignedHeader + "." + urlSafeBase64("not json") + "."))
    }

    // MARK: - Form body

    func testFormBodySortsKeysAndEncodesQueryValues() throws {
        let params = [
            "redirect_uri": "camundacompanion://callback",
            "grant_type": "authorization_code",
            "client_id": "companion-ios",
            "code_verifier": "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        ]

        let data = try XCTUnwrap(OIDCClient.formBody(params))
        let body = try XCTUnwrap(String(data: data, encoding: .utf8))

        // Keys are sorted; Foundation's URLComponents leaves RFC 3986 query-safe
        // characters (`:` and `/`) literal, so the redirect URI stays readable.
        XCTAssertEqual(
            body,
            "client_id=companion-ios&code_verifier=dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk&grant_type=authorization_code&redirect_uri=camundacompanion://callback"
        )
    }

    func testFormBodyEncodesDelimitersAndRoundTrips() throws {
        let params = ["b": "hello world", "a": "x=y&z=1"]

        let data = try XCTUnwrap(OIDCClient.formBody(params))
        let body = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertEqual(body, "a=x%3Dy%26z%3D1&b=hello%20world")

        let components = try XCTUnwrap(URLComponents(string: "https://example.test/token?" + body))
        let items = try XCTUnwrap(components.queryItems)
        XCTAssertEqual(items.map(\.name), ["a", "b"])
        XCTAssertEqual(items.first(where: { $0.name == "a" })?.value, "x=y&z=1")
        XCTAssertEqual(items.first(where: { $0.name == "b" })?.value, "hello world")
    }
}
