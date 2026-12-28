import Foundation
import XCTest
@testable import CamundaCompanion

final class ClusterConfigTests: XCTestCase {

    private func decode(_ json: String) throws -> ClusterConfig {
        try JSONDecoder().decode(ClusterConfig.self, from: Data(json.utf8))
    }

    func testDecodesLegacyJSONWithDefaultsForNewFields() throws {
        let config = try decode(#"{"baseURL":"http://x:8080/v2","authMode":"basic","username":"u"}"#)

        XCTAssertEqual(config.baseURL, "http://x:8080/v2")
        XCTAssertEqual(config.authMode, .basic)
        XCTAssertEqual(config.username, "u")
        XCTAssertEqual(config.oidcIssuer, "")
        XCTAssertEqual(config.oidcClientID, "")
        XCTAssertEqual(config.oidcScopes, "openid profile")
        XCTAssertEqual(config.pushRelayURL, "")
    }

    func testDecodesEmptyJSONWithAllDefaults() throws {
        let config = try decode("{}")

        XCTAssertEqual(config.baseURL, "http://localhost:8080/v2")
        XCTAssertEqual(config.authMode, .none)
        XCTAssertEqual(config.username, "")
        XCTAssertEqual(config.oidcIssuer, "")
        XCTAssertEqual(config.oidcClientID, "")
        XCTAssertEqual(config.oidcScopes, "openid profile")
        XCTAssertEqual(config.pushRelayURL, "")
        XCTAssertEqual(config, ClusterConfig())
    }

    func testEncodeDecodeRoundTrip() throws {
        var config = ClusterConfig()
        config.baseURL = "https://cluster.example.com:8443/v2"
        config.authMode = .oidc
        config.username = "alice"
        config.oidcIssuer = "https://id.example.com/realms/camunda"
        config.oidcClientID = "companion-ios"
        config.oidcScopes = "openid profile email"
        config.pushRelayURL = "https://relay.example.com"

        let data = try JSONEncoder().encode(config)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(json.contains("\"authMode\":\"oidc\""))
        XCTAssertTrue(json.contains("\"oidcScopes\":\"openid profile email\""))
        XCTAssertTrue(json.contains("\"username\":\"alice\""))

        let decoded = try JSONDecoder().decode(ClusterConfig.self, from: data)
        XCTAssertEqual(decoded, config)
    }

    func testAuthModeRawValues() {
        XCTAssertEqual(AuthMode.none.rawValue, "none")
        XCTAssertEqual(AuthMode.basic.rawValue, "basic")
        XCTAssertEqual(AuthMode.bearer.rawValue, "bearer")
        XCTAssertEqual(AuthMode.oidc.rawValue, "oidc")

        XCTAssertEqual(AuthMode(rawValue: "none"), AuthMode.none)
        XCTAssertEqual(AuthMode(rawValue: "basic"), AuthMode.basic)
        XCTAssertEqual(AuthMode(rawValue: "bearer"), AuthMode.bearer)
        XCTAssertEqual(AuthMode(rawValue: "oidc"), AuthMode.oidc)
        XCTAssertNil(AuthMode(rawValue: "unknown"))

        XCTAssertEqual(AuthMode.allCases.map(\.rawValue), ["none", "basic", "bearer", "oidc"])
    }

    func testDecodesEveryAuthModeFromJSON() throws {
        for mode in AuthMode.allCases {
            let config = try decode("{\"authMode\":\"\(mode.rawValue)\"}")
            XCTAssertEqual(config.authMode, mode)
        }
    }
}
