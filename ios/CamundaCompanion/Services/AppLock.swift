import Foundation
import LocalAuthentication

/// Face ID / Touch ID / passcode gate in front of the app's content.
@MainActor
final class AppLock: ObservableObject {
    @Published var isUnlocked = false
    @Published var error: String?

    func lock() {
        isUnlocked = false
    }

    func unlock() async {
        let context = LAContext()
        error = nil
        var policyError: NSError?
        let policy = LAPolicy.deviceOwnerAuthentication
        guard context.canEvaluatePolicy(policy, error: &policyError) else {
            // No biometrics or passcode set on this device: never lock the user out.
            isUnlocked = true
            return
        }
        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: "Unlock Camunda Companion")
            isUnlocked = success
        } catch {
            self.error = error.localizedDescription
        }
    }
}
