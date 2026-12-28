import Foundation

/// Bundled sample data shown when the app is launched with `-demoMode`.
/// Used for App Store screenshots and local demos without a cluster.
enum SampleData {
    static let tasks: [UserTask] = [
        UserTask(
            userTaskKey: 2251799813685260,
            name: "Approve supplier invoice",
            state: "CREATED",
            assignee: nil,
            elementId: "Task_ApproveInvoice",
            processInstanceKey: 2251799813685249,
            processName: "Invoice approval",
            creationDate: "2026-12-27T09:12:00Z",
            dueDate: "2026-12-30T17:00:00Z",
            followUpDate: nil,
            candidateGroups: ["finance"]
        ),
        UserTask(
            userTaskKey: 2251799813685261,
            name: "Review onboarding checklist",
            state: "CREATED",
            assignee: "demo",
            elementId: "Task_ReviewChecklist",
            processInstanceKey: 2251799813685252,
            processName: "Customer onboarding",
            creationDate: "2026-12-27T08:40:00Z",
            dueDate: "2026-12-28T12:00:00Z",
            followUpDate: nil,
            candidateGroups: ["operations"]
        ),
        UserTask(
            userTaskKey: 2251799813685262,
            name: "Confirm delivery window",
            state: "CREATED",
            assignee: nil,
            elementId: "Task_ConfirmDelivery",
            processInstanceKey: 2251799813685255,
            processName: "Order fulfilment",
            creationDate: "2026-12-26T16:05:00Z",
            dueDate: "2026-12-29T09:00:00Z",
            followUpDate: nil,
            candidateGroups: ["logistics"]
        )
    ]

    static let incidents: [Incident] = [
        Incident(
            incidentKey: 2251799813685290,
            processDefinitionKey: 2251799813685001,
            processInstanceKey: 2251799813685249,
            elementId: "ServiceTask_ChargeCard",
            errorType: "JOB_NO_RETRIES",
            errorMessage: "Payment gateway returned HTTP 503 after all retries were exhausted.",
            state: "ACTIVE",
            creationTime: "2026-12-27T09:03:00Z",
            jobKey: 2251799813685289
        ),
        Incident(
            incidentKey: 2251799813685291,
            processDefinitionKey: 2251799813685002,
            processInstanceKey: 2251799813685255,
            elementId: "ServiceTask_CreateShipment",
            errorType: "EXTRACT_VALUE_ERROR",
            errorMessage: "Failed to evaluate expression shipping.destination — variable is null.",
            state: "ACTIVE",
            creationTime: "2026-12-27T07:51:00Z",
            jobKey: 2251799813685288
        )
    ]

    /// Bundled sample delegation requests shown in demo mode (dates are relative to launch).
    static let approvals: [ApprovalRequest] = {
        let now = Date()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [
            ApprovalRequest(
                id: "demo-1001",
                title: "Deploy payments-api v2.4.1 to production",
                agentName: "release-agent",
                agentId: "agent:release@ci",
                resource: "kubernetes/prod/payments-api",
                scopes: ["deploy:write", "rollback"],
                justification: "Release 2.4.1 passed staging smoke tests and is inside the change window.",
                bindingCode: "K7-QX2",
                durationMinutes: 30,
                requestedAt: iso.string(from: now),
                expiresAt: iso.string(from: now.addingTimeInterval(1800)),
                status: "pending",
                decidedAt: nil,
                decidedBy: nil,
                denyReason: nil
            ),
            ApprovalRequest(
                id: "demo-1002",
                title: "Read customer invoices for Q4 reconciliation",
                agentName: "finance-recon-agent",
                agentId: "agent:finance-recon",
                resource: "api.finance.internal/invoices",
                scopes: ["invoices:read"],
                justification: "Monthly reconciliation run; read-only for 90 days of invoices.",
                bindingCode: "M3-88T",
                durationMinutes: 15,
                requestedAt: iso.string(from: now.addingTimeInterval(-240)),
                expiresAt: iso.string(from: now.addingTimeInterval(660)),
                status: "pending",
                decidedAt: nil,
                decidedBy: nil,
                denyReason: nil
            ),
            ApprovalRequest(
                id: "demo-1003",
                title: "Refund order #48213 ($120.00)",
                agentName: "support-agent",
                agentId: "agent:support-bot",
                resource: "shopify/stores/eu/orders",
                scopes: ["orders:write", "refunds:create"],
                justification: "Customer reported a duplicate charge; evidence attached in ticket #48213.",
                bindingCode: "R9-4LM",
                durationMinutes: 10,
                requestedAt: iso.string(from: now.addingTimeInterval(-3600)),
                expiresAt: iso.string(from: now.addingTimeInterval(-3000)),
                status: "approved",
                decidedAt: iso.string(from: now.addingTimeInterval(-3540)),
                decidedBy: "hamza",
                denyReason: nil
            ),
            ApprovalRequest(
                id: "demo-1004",
                title: "Email 312 stale leads a re-engagement offer",
                agentName: "growth-agent",
                agentId: "agent:growth",
                resource: "crm/lists/stale-leads",
                scopes: ["email:send", "crm:read"],
                justification: "Q1 campaign to leads untouched for 12 months.",
                bindingCode: "B2-77V",
                durationMinutes: 20,
                requestedAt: iso.string(from: now.addingTimeInterval(-7200)),
                expiresAt: iso.string(from: now.addingTimeInterval(-6500)),
                status: "denied",
                decidedAt: iso.string(from: now.addingTimeInterval(-7000)),
                decidedBy: "hamza",
                denyReason: "Needs marketing sign-off and opt-out review first."
            )
        ]
    }()
}
