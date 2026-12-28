import UIKit
import UserNotifications

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let approve = UNNotificationAction(identifier: ApprovalNotification.approve, title: "Approve", options: [])
        let deny = UNNotificationAction(identifier: ApprovalNotification.deny, title: "Deny", options: [.destructive])
        let approvalCategory = UNNotificationCategory(
            identifier: ApprovalNotification.category,
            actions: [approve, deny],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([approvalCategory])
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        PushService.shared.didRegister(deviceToken: hex)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushService.shared.didFailToRegister(error: error)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    /// Handles notification actions and taps:
    /// - Approve / Deny on an agent approval alert: decision is sent straight to the relay.
    /// - Tap on an incident alert: open the Incidents tab.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo

        if response.actionIdentifier == ApprovalNotification.approve || response.actionIdentifier == ApprovalNotification.deny,
           let approvalId = userInfo["approvalId"] as? String {
            let approve = response.actionIdentifier == ApprovalNotification.approve
            Task {
                if let client = ApprovalClient.fromStoredConfig() {
                    _ = try? await client.decide(id: approvalId, approve: approve)
                    await MainActor.run {
                        NotificationCenter.default.post(name: .approvalsChanged, object: nil)
                    }
                }
                completionHandler()
            }
            return
        }

        if userInfo["approvalId"] != nil {
            NotificationCenter.default.post(name: .openApprovalsTab, object: nil)
        }
        if userInfo["incidentKey"] != nil {
            NotificationCenter.default.post(name: .openIncidentsTab, object: nil)
        }
        completionHandler()
    }
}

extension Notification.Name {
    static let openIncidentsTab = Notification.Name("dev.hamzamasood.camundacompanion.openIncidentsTab")
    static let openApprovalsTab = Notification.Name("dev.hamzamasood.camundacompanion.openApprovalsTab")
    static let approvalsChanged = Notification.Name("dev.hamzamasood.camundacompanion.approvalsChanged")
}
