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
}
