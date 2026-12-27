import ActivityKit
import Foundation

/// Shared between the app and the widget extension (Live Activity).
struct PendingTasksAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var count: Int
        var topTaskName: String?
    }

    var processLabel: String
}
