import Foundation
import XCTest
@testable import CamundaCompanion

final class APIClientTests: XCTestCase {

    private func normalized(_ string: String) -> String {
        let url = URL(string: string)!
        return APIClient.normalized(url).absoluteString
    }

    // MARK: - URL normalization

    func testNormalizedAppendsV2ToBareHost() {
        XCTAssertEqual(normalized("http://localhost:8080"), "http://localhost:8080/v2")
        XCTAssertEqual(normalized("http://localhost:8080/"), "http://localhost:8080/v2")
        XCTAssertEqual(normalized("https://cluster.example.com"), "https://cluster.example.com/v2")
        XCTAssertEqual(normalized("https://cluster.example.com/"), "https://cluster.example.com/v2")
    }

    func testNormalizedKeepsExistingV2() {
        XCTAssertEqual(normalized("http://localhost:8080/v2"), "http://localhost:8080/v2")
        XCTAssertEqual(normalized("http://localhost:8080/v2/"), "http://localhost:8080/v2")
        XCTAssertEqual(normalized("https://x/api/v2"), "https://x/api/v2")
        XCTAssertEqual(normalized("https://x/api/v2/"), "https://x/api/v2")
        // The check is case-insensitive and does not rewrite the user's URL.
        XCTAssertEqual(normalized("https://x/api/V2"), "https://x/api/V2")
    }

    func testNormalizedAppendsV2ToAPathWithoutIt() {
        XCTAssertEqual(normalized("https://x/api"), "https://x/api/v2")
        XCTAssertEqual(normalized("https://x/api/"), "https://x/api/v2")
    }

    func testClientNormalizesBaseURLOnInit() {
        let client = APIClient(baseURL: URL(string: "http://localhost:8080")!, authHeader: nil)
        XCTAssertEqual(client.baseURL.absoluteString, "http://localhost:8080/v2")
    }

    // MARK: - Open user task states

    func testOpenUserTaskStatesAreTheFiveOpenStates() {
        XCTAssertEqual(APIClient.openUserTaskStates, ["CREATING", "CREATED", "ASSIGNING", "UPDATING", "COMPLETING"])
        XCTAssertEqual(APIClient.openUserTaskStates.count, 5)
    }

    func testOpenUserTaskStatesExcludeTerminalStates() {
        let open = Set(APIClient.openUserTaskStates)
        XCTAssertEqual(open.count, 5)
        for terminal in ["COMPLETED", "CANCELED", "CANCELING", "FAILED"] {
            XCTAssertFalse(open.contains(terminal), "\(terminal) is terminal and must not be treated as open")
        }
    }
}
