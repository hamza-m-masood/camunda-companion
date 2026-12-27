import ActivityKit
import Foundation

/// Keeps the pending-tasks Live Activity in sync with what the app last loaded.
enum LiveActivityController {
    static func sync(count: Int, topTaskName: String?) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = PendingTasksAttributes.ContentState(count: count, topTaskName: topTaskName)

        if let activity = Activity<PendingTasksAttributes>.activities.first {
            if count > 0 {
                await activity.update(ActivityContent(state: state, staleDate: nil))
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        } else if count > 0 {
            let attributes = PendingTasksAttributes(processLabel: "Camunda")
            let content = ActivityContent(state: state, staleDate: nil)
            _ = try? Activity<PendingTasksAttributes>.request(attributes: attributes, content: content, pushType: nil)
        }
    }
}
