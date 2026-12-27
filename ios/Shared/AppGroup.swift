import Foundation

/// App Group storage shared by the app (writer) and the widget extension (reader).
enum AppGroup {
    static let identifier = "group.dev.hamzamasood.camundacompanion"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: identifier) ?? .standard
    }

    static let pendingNamesKey = "pendingTasks.names"

    static func storePending(names: [String]) {
        defaults.set(names, forKey: pendingNamesKey)
        defaults.set(names.count, forKey: "pendingTasks.count")
    }

    static func pendingNames() -> [String] {
        defaults.stringArray(forKey: pendingNamesKey) ?? []
    }
}
