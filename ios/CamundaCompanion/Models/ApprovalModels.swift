import Foundation

/// A request from an AI agent (or any automated principal) to act on the user's behalf.
/// Created by the push relay (`POST /approvals`, see push-relay/) and approved or denied
/// on this device. Mirrors the request object the relay stores in KV.
struct ApprovalRequest: Codable, Identifiable, Equatable {
    let id: String
    var title: String
    var agentName: String
    var agentId: String?
    var resource: String
    var scopes: [String]
    var justification: String?
    var bindingCode: String?
    var durationMinutes: Int?
    var requestedAt: String?
    var expiresAt: String?
    var status: String
    var decidedAt: String?
    var decidedBy: String?
    var denyReason: String?

    var isPending: Bool { status == "pending" }

    var expiresDate: Date? { Self.parseDate(expiresAt) }
    var requestedDate: Date? { Self.parseDate(requestedAt) }
    var decidedDate: Date? { Self.parseDate(decidedAt) }

    /// Pending but past its expiry: the relay will flip it to `expired` on its next sweep.
    var isOverdue: Bool {
        guard isPending, let expiresDate else { return false }
        return expiresDate <= Date()
    }

    var statusLabel: String {
        switch status {
        case "pending": return isOverdue ? "EXPIRED" : "PENDING"
        case "approved": return "APPROVED"
        case "denied": return "DENIED"
        case "expired": return "EXPIRED"
        default: return status.uppercased()
        }
    }

    static func parseDate(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }
}

struct ApprovalListResponse: Decodable {
    let items: [ApprovalRequest]
}

/// Notification category / action identifiers shared by the relay payload and AppDelegate.
enum ApprovalNotification {
    static let category = "APPROVAL"
    static let approve = "APPROVE"
    static let deny = "DENY"
}
