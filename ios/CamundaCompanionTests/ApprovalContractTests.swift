import Foundation
import XCTest
@testable import CamundaCompanion

final class ApprovalContractTests: XCTestCase {

    // MARK: - Helpers

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: - Sample data

    func testSampleApprovalsCountAndPendingCount() {
        let approvals = SampleData.approvals

        XCTAssertEqual(approvals.count, 4)
        XCTAssertEqual(approvals.filter { $0.status == "pending" }.count, 2)
        XCTAssertEqual(approvals.filter { $0.isPending }.count, 2)
    }

    // MARK: - ApprovalListResponse

    func testDecodesApprovalListResponse() throws {
        let json = #"""
        {
          "items": [
            {
              "id": "approval-1",
              "title": "Deploy payments-api",
              "agentName": "release-agent",
              "resource": "kubernetes/prod/payments-api",
              "scopes": ["deploy:write"],
              "status": "pending"
            },
            {
              "id": "approval-2",
              "title": "Read customer invoices",
              "agentName": "finance-recon-agent",
              "agentId": "agent:finance-recon",
              "resource": "api.finance.internal/invoices",
              "scopes": ["invoices:read"],
              "status": "approved",
              "decidedAt": "2026-12-28T01:20:00.000Z",
              "decidedBy": "hamza"
            }
          ]
        }
        """#
        let response = try decode(ApprovalListResponse.self, json)

        XCTAssertEqual(response.items.count, 2)
        XCTAssertEqual(response.items.map { $0.id }, ["approval-1", "approval-2"])
        XCTAssertEqual(response.items[0].scopes, ["deploy:write"])
        XCTAssertEqual(response.items[0].status, "pending")
        XCTAssertTrue(response.items[0].isPending)
        XCTAssertNil(response.items[0].agentId)
        XCTAssertNil(response.items[0].decidedAt)
        XCTAssertEqual(response.items[1].agentId, "agent:finance-recon")
        XCTAssertEqual(response.items[1].status, "approved")
        XCTAssertFalse(response.items[1].isPending)
        XCTAssertEqual(response.items[1].decidedBy, "hamza")
        XCTAssertNotNil(response.items[1].decidedDate)
    }

    func testDecodesEmptyApprovalListResponse() throws {
        let response = try decode(ApprovalListResponse.self, #"{"items":[]}"#)
        XCTAssertTrue(response.items.isEmpty)
    }

    func testApprovalListResponseRequiresItems() {
        XCTAssertThrowsError(try decode(ApprovalListResponse.self, "{}"))
    }

    // MARK: - ApprovalClient configuration

    func testApprovalClientTrimsTrailingSlashes() throws {
        let client = try XCTUnwrap(ApprovalClient(baseURLString: "https://relay.example.com///", token: "secret"))
        XCTAssertEqual(client.baseURL.absoluteString, "https://relay.example.com")
    }

    func testApprovalClientRejectsEmptyAndSchemalessURLs() {
        XCTAssertNil(ApprovalClient(baseURLString: "", token: "secret"))
        XCTAssertNil(ApprovalClient(baseURLString: "   \n", token: "secret"))
        XCTAssertNil(ApprovalClient(baseURLString: "relay.example.com", token: "secret"))
    }

    func testApprovalErrorDescription() {
        XCTAssertEqual(ApprovalError(status: 500, body: "").errorDescription, "Approval request failed (HTTP 500).")
        XCTAssertEqual(ApprovalError(status: 403, body: "forbidden").errorDescription, "HTTP 403: forbidden")
    }

    // MARK: - AppState (demo mode)

    @MainActor
    func testDemoModeSplitsPendingApprovalsFromHistory() async {
        let state = AppState()
        state.startDemo()
        await state.loadApprovals()

        XCTAssertEqual(state.approvals.count, 2)
        XCTAssertEqual(state.approvalHistory.count, 2)
        XCTAssertTrue(state.approvals.allSatisfy { $0.status == "pending" && !$0.isOverdue })
        XCTAssertTrue(state.approvalHistory.allSatisfy { $0.status != "pending" })
        XCTAssertNil(state.approvalsError)

        let message = await state.decideApproval(id: "demo-1001", approve: true)
        XCTAssertEqual(message, "Demo mode: decisions are read-only.")
    }
}
