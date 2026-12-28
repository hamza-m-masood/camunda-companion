import Foundation
import XCTest
@testable import CamundaCompanion

final class ApprovalModelsTests: XCTestCase {

    // MARK: - Helpers

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    /// ISO-8601 timestamp (fractional seconds) relative to now, matching the relay's format.
    private func timestamp(_ offset: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date().addingTimeInterval(offset))
    }

    /// Memberwise-init helper; argument order follows ApprovalRequest's declaration order.
    private func approval(
        id: String = "approval-1",
        status: String,
        expiresAt: String? = nil,
        decidedAt: String? = nil
    ) -> ApprovalRequest {
        ApprovalRequest(
            id: id,
            title: "Deploy payments-api v2.4.1 to production",
            agentName: "release-agent",
            agentId: "agent:release@ci",
            resource: "kubernetes/prod/payments-api",
            scopes: ["deploy:write"],
            justification: "Change window approved for staging-verified release.",
            bindingCode: "K7-QX2",
            durationMinutes: 30,
            requestedAt: timestamp(-600),
            expiresAt: expiresAt,
            status: status,
            decidedAt: decidedAt,
            decidedBy: status == "pending" ? nil : "hamza",
            denyReason: status == "denied" ? "Not in change window." : nil
        )
    }

    // MARK: - Relay JSON decoding

    func testDecodesRelayApprovalRequest() throws {
        let json = #"""
        {
          "id": "apr_01J9Z3K4M5",
          "title": "Deploy payments-api v2.4.1 to production",
          "agentName": "release-agent",
          "agentId": "agent:release@ci",
          "resource": "kubernetes/prod/payments-api",
          "scopes": ["deploy:write", "rollback"],
          "justification": "Release 2.4.1 passed staging smoke tests and is inside the change window.",
          "bindingCode": "K7-QX2",
          "durationMinutes": 30,
          "requestedAt": "2026-12-28T01:15:00.250Z",
          "expiresAt": "2026-12-28T02:15:00.250Z",
          "status": "pending",
          "decidedAt": null,
          "decidedBy": null,
          "denyReason": null
        }
        """#
        let request = try decode(ApprovalRequest.self, json)

        XCTAssertEqual(request.id, "apr_01J9Z3K4M5")
        XCTAssertEqual(request.title, "Deploy payments-api v2.4.1 to production")
        XCTAssertEqual(request.agentName, "release-agent")
        XCTAssertEqual(request.agentId, "agent:release@ci")
        XCTAssertEqual(request.resource, "kubernetes/prod/payments-api")
        XCTAssertEqual(request.scopes, ["deploy:write", "rollback"])
        XCTAssertEqual(request.justification, "Release 2.4.1 passed staging smoke tests and is inside the change window.")
        XCTAssertEqual(request.bindingCode, "K7-QX2")
        XCTAssertEqual(request.durationMinutes, 30)
        XCTAssertEqual(request.requestedAt, "2026-12-28T01:15:00.250Z")
        XCTAssertEqual(request.expiresAt, "2026-12-28T02:15:00.250Z")
        XCTAssertEqual(request.status, "pending")
        XCTAssertNil(request.decidedAt)
        XCTAssertNil(request.decidedBy)
        XCTAssertNil(request.denyReason)

        XCTAssertTrue(request.isPending)
        XCTAssertEqual(request.requestedDate?.timeIntervalSince1970 ?? 0, 1798420500.25, accuracy: 0.001)
        XCTAssertEqual(request.expiresDate?.timeIntervalSince1970 ?? 0, 1798424100.25, accuracy: 0.001)
        XCTAssertNil(request.decidedDate)
    }

    func testDecodesMinimalApprovalRequestWithMissingOptionals() throws {
        let json = #"""
        {
          "id": "approval-min",
          "title": "Read ledger",
          "agentName": "audit-agent",
          "resource": "ledger/read",
          "scopes": [],
          "status": "pending"
        }
        """#
        let request = try decode(ApprovalRequest.self, json)

        XCTAssertEqual(request.id, "approval-min")
        XCTAssertEqual(request.title, "Read ledger")
        XCTAssertEqual(request.agentName, "audit-agent")
        XCTAssertEqual(request.resource, "ledger/read")
        XCTAssertTrue(request.scopes.isEmpty)
        XCTAssertEqual(request.status, "pending")
        XCTAssertNil(request.agentId)
        XCTAssertNil(request.justification)
        XCTAssertNil(request.bindingCode)
        XCTAssertNil(request.durationMinutes)
        XCTAssertNil(request.requestedAt)
        XCTAssertNil(request.expiresAt)
        XCTAssertNil(request.decidedAt)
        XCTAssertNil(request.decidedBy)
        XCTAssertNil(request.denyReason)
        XCTAssertNil(request.requestedDate)
        XCTAssertNil(request.expiresDate)
        XCTAssertNil(request.decidedDate)
        XCTAssertFalse(request.isOverdue)
        XCTAssertEqual(request.statusLabel, "PENDING")
    }

    func testDecodesDecidedApprovalRequestWithFractionalDates() throws {
        let json = #"""
        {
          "id": "apr_denied",
          "title": "Email 312 stale leads",
          "agentName": "growth-agent",
          "resource": "crm/lists/stale-leads",
          "scopes": ["email:send", "crm:read"],
          "durationMinutes": 20,
          "requestedAt": "2026-12-27T23:15:00.500Z",
          "expiresAt": "2026-12-27T23:35:00.500Z",
          "status": "denied",
          "decidedAt": "2026-12-27T23:16:02.125Z",
          "decidedBy": "hamza",
          "denyReason": "Needs marketing sign-off first."
        }
        """#
        let request = try decode(ApprovalRequest.self, json)

        XCTAssertFalse(request.isPending)
        XCTAssertEqual(request.status, "denied")
        XCTAssertEqual(request.statusLabel, "DENIED")
        XCTAssertEqual(request.decidedBy, "hamza")
        XCTAssertEqual(request.denyReason, "Needs marketing sign-off first.")
        XCTAssertNotNil(request.decidedDate)
        XCTAssertEqual(request.decidedDate?.timeIntervalSince(request.requestedDate ?? Date.distantFuture) ?? 0, 61.625, accuracy: 0.001)
    }

    // MARK: - Sample data

    func testSampleApprovalsContainTwoPendingAndTwoDecided() {
        let approvals = SampleData.approvals

        XCTAssertEqual(approvals.count, 4)
        XCTAssertEqual(approvals.filter { $0.status == "pending" }.count, 2)
        XCTAssertEqual(approvals.filter { $0.isPending }.count, 2)
        XCTAssertEqual(approvals.filter { !$0.isPending }.count, 2)
        XCTAssertEqual(Set(approvals.map { $0.id }).count, 4, "sample ids must be unique")
        XCTAssertEqual(
            Set(approvals.map { $0.id }),
            Set(["demo-1001", "demo-1002", "demo-1003", "demo-1004"])
        )

        for approval in approvals {
            XCTAssertFalse(approval.id.isEmpty)
            XCTAssertFalse(approval.title.isEmpty)
            XCTAssertFalse(approval.agentName.isEmpty)
            XCTAssertFalse(approval.resource.isEmpty)
            XCTAssertFalse(approval.scopes.isEmpty, "\(approval.id) must declare at least one scope")
            XCTAssertNotNil(approval.requestedDate, "\(approval.id) requestedAt must parse")
            XCTAssertNotNil(approval.expiresDate, "\(approval.id) expiresAt must parse")
        }

        let pending = approvals.filter { $0.status == "pending" }
        XCTAssertTrue(pending.allSatisfy { $0.decidedAt == nil && $0.decidedDate == nil && $0.decidedBy == nil })
        XCTAssertTrue(pending.allSatisfy { !$0.isOverdue }, "demo pending items are valid for 11+ minutes")
        XCTAssertTrue(pending.allSatisfy { $0.statusLabel == "PENDING" })

        let approved = approvals.filter { $0.status == "approved" }
        XCTAssertEqual(approved.count, 1)
        XCTAssertEqual(approved.first?.statusLabel, "APPROVED")
        XCTAssertNotNil(approved.first?.decidedDate)
        XCTAssertNotNil(approved.first?.decidedBy)

        let denied = approvals.filter { $0.status == "denied" }
        XCTAssertEqual(denied.count, 1)
        XCTAssertEqual(denied.first?.statusLabel, "DENIED")
        XCTAssertNotNil(denied.first?.decidedDate)
        XCTAssertNotNil(denied.first?.denyReason)
        XCTAssertTrue(denied.first?.isOverdue == false)
    }

    // MARK: - Overdue

    func testIsOverdueForPendingPastExpiry() {
        let request = approval(id: "past", status: "pending", expiresAt: timestamp(-60))

        XCTAssertTrue(request.isOverdue)
        XCTAssertEqual(request.statusLabel, "EXPIRED")
    }

    func testIsNotOverdueForPendingFutureExpiry() {
        let request = approval(id: "future", status: "pending", expiresAt: timestamp(3600))

        XCTAssertFalse(request.isOverdue)
        XCTAssertEqual(request.statusLabel, "PENDING")
    }

    func testIsNotOverdueForDecidedRecordsWithPastExpiry() {
        let past = timestamp(-3600)
        let decidedAt = timestamp(-3500)

        for status in ["approved", "denied", "expired"] {
            let request = approval(
                id: "decided-\(status)",
                status: status,
                expiresAt: past,
                decidedAt: decidedAt
            )
            XCTAssertFalse(request.isPending, "\(status) is not pending")
            XCTAssertFalse(request.isOverdue, "\(status) records are never overdue")
            XCTAssertNotNil(request.decidedDate)
        }
    }

    func testPendingWithoutExpiryIsNotOverdue() {
        let request = approval(id: "no-expiry", status: "pending", expiresAt: nil)

        XCTAssertTrue(request.isPending)
        XCTAssertFalse(request.isOverdue)
        XCTAssertEqual(request.statusLabel, "PENDING")
    }

    // MARK: - Status labels

    func testStatusLabelMapping() {
        XCTAssertEqual(approval(id: "p1", status: "pending", expiresAt: timestamp(3600)).statusLabel, "PENDING")
        XCTAssertEqual(approval(id: "p2", status: "pending", expiresAt: timestamp(-3600)).statusLabel, "EXPIRED")
        XCTAssertEqual(approval(id: "a1", status: "approved").statusLabel, "APPROVED")
        XCTAssertEqual(approval(id: "d1", status: "denied").statusLabel, "DENIED")
        XCTAssertEqual(approval(id: "e1", status: "expired").statusLabel, "EXPIRED")
        XCTAssertEqual(approval(id: "u1", status: "cancelled").statusLabel, "CANCELLED")
    }

    // MARK: - Date parsing

    func testParseDateWithFractionalSeconds() throws {
        let date = try XCTUnwrap(ApprovalRequest.parseDate("2026-12-28T01:15:00.250Z"))
        XCTAssertEqual(date.timeIntervalSince1970, 1798420500.25, accuracy: 0.001)
    }

    func testParseDateWithoutFractionalSeconds() throws {
        let date = try XCTUnwrap(ApprovalRequest.parseDate("2026-12-28T01:15:00Z"))
        XCTAssertEqual(date.timeIntervalSince1970, 1798420500.0, accuracy: 0.001)
    }

    func testParseDateAcceptsBothFractionalAndPlainForms() throws {
        let fractional = try XCTUnwrap(ApprovalRequest.parseDate("2026-12-28T01:15:00.250Z"))
        let plain = try XCTUnwrap(ApprovalRequest.parseDate("2026-12-28T01:15:00Z"))
        XCTAssertEqual(fractional.timeIntervalSince1970, plain.timeIntervalSince1970 + 0.25, accuracy: 0.001)
    }

    func testParseDateRejectsMissingAndMalformedValues() {
        XCTAssertNil(ApprovalRequest.parseDate(nil))
        XCTAssertNil(ApprovalRequest.parseDate(""))
        XCTAssertNil(ApprovalRequest.parseDate("not-a-date"))
        XCTAssertNil(ApprovalRequest.parseDate("2026-12-28"))
    }

    // MARK: - Notification identifiers

    func testApprovalNotificationIdentifiers() {
        XCTAssertEqual(ApprovalNotification.category, "APPROVAL")
        XCTAssertEqual(ApprovalNotification.approve, "APPROVE")
        XCTAssertEqual(ApprovalNotification.deny, "DENY")
    }
}
