import Foundation
import UIKit
import UserNotifications

/// Push notification registration and relay registration.
final class PushService: ObservableObject {
    static let shared = PushService()

    @Published var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var deviceToken: String?
    @Published var lastError: String?

    private let tokenKey = "push.deviceToken"

    init() {
        deviceToken = UserDefaults.standard.string(forKey: tokenKey)
    }

    func refreshStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        await MainActor.run {
            self.authorizationStatus = settings.authorizationStatus
        }
    }

    func requestAuthorizationAndRegister() async {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
            await MainActor.run {
                self.lastError = nil
                if granted {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        } catch {
            await MainActor.run {
                self.lastError = error.localizedDescription
            }
        }
        await refreshStatus()
    }

    func didRegister(deviceToken hex: String) {
        UserDefaults.standard.set(hex, forKey: tokenKey)
        DispatchQueue.main.async {
            self.deviceToken = hex
            self.lastError = nil
        }
    }

    func didFailToRegister(error: Error) {
        DispatchQueue.main.async {
            self.lastError = error.localizedDescription
        }
    }

    /// Registers this device's APNs token with the push relay. Returns nil on success or an error message.
    func registerWithRelay(relayURL: String, relayToken: String) async -> String? {
        let token = deviceToken ?? UserDefaults.standard.string(forKey: tokenKey) ?? ""
        guard !token.isEmpty else {
            return "Enable notifications first to get an APNs device token."
        }

        let trimmed = relayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed), components.scheme != nil else {
            return "Enter a valid relay URL, for example https://your-relay.workers.dev."
        }
        if !components.path.hasSuffix("/") { components.path += "/" }
        components.path += "register"
        guard let url = components.url else { return "Enter a valid relay URL." }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(relayToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["deviceToken": token])

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let body = String(data: data, encoding: .utf8) ?? ""
                return "Relay rejected registration: \(body.prefix(200))"
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
