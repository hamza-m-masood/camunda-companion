import Foundation

/// App Group storage shared by the app (writer) and the widget extension (reader).
/// Falls back to a no-op when the App Group container is unavailable (for example
/// on unsigned simulator builds without entitlements) so it can never block the app.
enum AppGroup {
    static let identifier = "group.dev.hamzamasood.camundacompanion"

    private static var defaults: UserDefaults? {
        guard FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) != nil else {
            return nil
        }
        return UserDefaults(suiteName: identifier)
    }

    static let pendingNamesKey = "pendingTasks.names"

    static func storePending(names: [String]) {
        guard let defaults else { return }
        defaults.set(names, forKey: pendingNamesKey)
        defaults.set(names.count, forKey: "pendingTasks.count")
    }

    static func pendingNames() -> [String] {
        defaults?.stringArray(forKey: pendingNamesKey) ?? []
    }
}
