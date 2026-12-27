import Foundation
import SwiftUI

enum AuthMode: String, Codable, CaseIterable, Identifiable {
    case none
    case basic
    case bearer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None (local dev)"
        case .basic: return "Basic auth"
        case .bearer: return "Bearer token"
        }
    }
}

struct ClusterConfig: Codable, Equatable {
    var baseURL: String = "http://localhost:8080/v2"
    var authMode: AuthMode = .none
    var username: String = ""
}

@MainActor
final class AppState: ObservableObject {
    enum ConnectionStatus: Equatable {
        case unknown
        case checking
        case connected(version: String)
        case failed(String)
    }

    @Published var config: ClusterConfig
    @Published var isConfigured: Bool
    @Published var connectionStatus: ConnectionStatus = .unknown

    private let defaults = UserDefaults.standard
    private let keychain = KeychainStore()
    private static let configKey = "cluster.config"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.configKey),
           let decoded = try? JSONDecoder().decode(ClusterConfig.self, from: data) {
            config = decoded
            isConfigured = true
        } else {
            config = ClusterConfig()
            isConfigured = false
        }
    }

    func save(config newValue: ClusterConfig, secret: String) {
        config = newValue
        if let data = try? JSONEncoder().encode(newValue) {
            defaults.set(data, forKey: Self.configKey)
        }

        switch newValue.authMode {
        case .none:
            keychain.remove(.basicUsername)
            keychain.remove(.basicPassword)
            keychain.remove(.bearerToken)
        case .basic:
            keychain.set(newValue.username, for: .basicUsername)
            if !secret.isEmpty { keychain.set(secret, for: .basicPassword) }
            keychain.remove(.bearerToken)
        case .bearer:
            if !secret.isEmpty { keychain.set(secret, for: .bearerToken) }
            keychain.remove(.basicUsername)
            keychain.remove(.basicPassword)
        }

        isConfigured = true
        connectionStatus = .unknown
    }

    func reset() {
        defaults.removeObject(forKey: Self.configKey)
        keychain.remove(.basicUsername)
        keychain.remove(.basicPassword)
        keychain.remove(.bearerToken)
        config = ClusterConfig()
        isConfigured = false
        connectionStatus = .unknown
    }

    func makeClient() -> APIClient? {
        let trimmed = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme, !scheme.isEmpty else {
            return nil
        }

        var header: String?
        switch config.authMode {
        case .none:
            header = nil
        case .basic:
            let username = keychain.get(.basicUsername)
            let password = keychain.get(.basicPassword)
            let encoded = Data("\(username):\(password)".utf8).base64EncodedString()
            header = "Basic \(encoded)"
        case .bearer:
            header = "Bearer \(keychain.get(.bearerToken))"
        }
        return APIClient(baseURL: url, authHeader: header)
    }

    func checkConnection() async {
        connectionStatus = .checking
        guard let client = makeClient() else {
            connectionStatus = .failed("Invalid base URL")
            return
        }
        do {
            let topology = try await client.topology()
            connectionStatus = .connected(version: topology.gatewayVersion ?? "connected")
        } catch {
            connectionStatus = .failed(error.localizedDescription)
        }
    }
}
