import Foundation
import SwiftUI

enum AuthMode: String, Codable, CaseIterable, Identifiable {
    case none
    case basic
    case bearer
    case oidc

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None (local dev)"
        case .basic: return "Basic auth"
        case .bearer: return "Bearer token"
        case .oidc: return "OIDC sign-in"
        }
    }
}

struct ClusterConfig: Codable, Equatable {
    var baseURL: String = "http://localhost:8080/v2"
    var authMode: AuthMode = .none
    var username: String = ""
    var oidcIssuer: String = ""
    var oidcClientID: String = ""
    var oidcScopes: String = "openid profile"
    var pushRelayURL: String = ""

    private enum CodingKeys: String, CodingKey {
        case baseURL, authMode, username, oidcIssuer, oidcClientID, oidcScopes, pushRelayURL
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = try container.decodeIfPresent(String.self, forKey: .baseURL) ?? "http://localhost:8080/v2"
        authMode = try container.decodeIfPresent(AuthMode.self, forKey: .authMode) ?? .none
        username = try container.decodeIfPresent(String.self, forKey: .username) ?? ""
        oidcIssuer = try container.decodeIfPresent(String.self, forKey: .oidcIssuer) ?? ""
        oidcClientID = try container.decodeIfPresent(String.self, forKey: .oidcClientID) ?? ""
        oidcScopes = try container.decodeIfPresent(String.self, forKey: .oidcScopes) ?? "openid profile"
        pushRelayURL = try container.decodeIfPresent(String.self, forKey: .pushRelayURL) ?? ""
    }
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
    @Published var tokens: OIDCTokens?
    @Published var account: OIDCAccount?
    @Published var authError: String?

    /// In-memory demo session started from the onboarding screen ("Explore with demo data").
    @Published var isDemoSession = false

    /// Face ID / Touch ID / passcode gate on launch. Persisted; on by default.
    @Published var requireFaceID: Bool {
        didSet { UserDefaults.standard.set(requireFaceID, forKey: Self.faceIDKey) }
    }

    /// Tab requested programmatically (0 Approvals, 1 Tasks, 2 Incidents, 3 Settings). Cleared by the tab view.
    @Published var requestedTab: Int?

    // MARK: - Agent approvals (push relay)

    /// Pending delegation requests from agents (newest first as returned by the relay).
    @Published var approvals: [ApprovalRequest] = []
    /// Approved / denied / expired requests, shown as history.
    @Published var approvalHistory: [ApprovalRequest] = []
    @Published var approvalsError: String?

    /// Launched with `DEMO_MODE=1` (or `-demoMode`): show bundled sample data.
    let isDemo: Bool

    /// True when sample data should be shown instead of hitting a cluster.
    var showsDemo: Bool { isDemo || isDemoSession }

    private let defaults = UserDefaults.standard
    private let keychain = KeychainStore()
    private let tokenStore = TokenStore()
    private let oidcClient = OIDCClient()
    private static let configKey = "cluster.config"
    private static let faceIDKey = "privacy.requireFaceID"

    init() {
        requireFaceID = (UserDefaults.standard.object(forKey: Self.faceIDKey) as? Bool) ?? true
        let environment = ProcessInfo.processInfo.environment
        isDemo = environment["DEMO_MODE"] == "1" || ProcessInfo.processInfo.arguments.contains("-demoMode")

        if let data = UserDefaults.standard.data(forKey: Self.configKey),
           let decoded = try? JSONDecoder().decode(ClusterConfig.self, from: data) {
            config = decoded
            isConfigured = true
        } else {
            config = ClusterConfig()
            isConfigured = false
        }

        tokens = tokenStore.load()
        if let idToken = tokens?.idToken, let decoded = OIDCClient.account(from: idToken) {
            account = decoded
        }
        if isDemo {
            isConfigured = true
        }
    }

    // MARK: - Configuration

    func startDemo() {
        isDemoSession = true
        isConfigured = true
        connectionStatus = .unknown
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
        case .oidc:
            keychain.remove(.basicUsername)
            keychain.remove(.basicPassword)
            keychain.remove(.bearerToken)
        }

        isConfigured = true
        connectionStatus = .unknown
    }

    func savePushRelay(url: String, token: String) {
        config.pushRelayURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Self.configKey)
        }
        if !token.isEmpty {
            keychain.set(token, for: .pushRelayToken)
        }
    }

    func relayToken() -> String {
        keychain.get(.pushRelayToken)
    }

    func reset() {
        defaults.removeObject(forKey: Self.configKey)
        keychain.remove(.basicUsername)
        keychain.remove(.basicPassword)
        keychain.remove(.bearerToken)
        keychain.remove(.pushRelayToken)
        tokenStore.clear()
        tokens = nil
        account = nil
        authError = nil
        isDemoSession = false
        approvals = []
        approvalHistory = []
        approvalsError = nil
        config = ClusterConfig()
        isConfigured = false
        connectionStatus = .unknown
    }

    // MARK: - OIDC

    var isSignedIn: Bool { tokens != nil }

    /// Identity used for the "Mine" task filter: the Basic-auth username, or the OIDC
    /// username / e-mail / subject claim of the signed-in account.
    var currentUserIdentity: String? {
        switch config.authMode {
        case .basic:
            let name = config.username.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? nil : name
        case .oidc:
            if let username = account?.username, !username.isEmpty { return username }
            if let email = account?.email, !email.isEmpty { return email }
            if let subject = account?.subject, !subject.isEmpty { return subject }
            return nil
        default:
            return nil
        }
    }

    func signInWithOIDC() async {
        authError = nil
        let issuerString = config.oidcIssuer.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientID = config.oidcClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let issuer = URL(string: issuerString), issuer.scheme != nil else {
            authError = "Enter a valid issuer URL, for example https://idp.example.com/realms/camunda."
            return
        }
        guard !clientID.isEmpty else {
            authError = "Enter the client ID of your public OIDC client."
            return
        }
        do {
            let discovery = try await oidcClient.discover(issuer: issuer)
            let response = try await oidcClient.authorize(
                discovery: discovery,
                clientID: clientID,
                scopes: config.oidcScopes
            )
            let updated = OIDCTokens(
                accessToken: response.accessToken,
                refreshToken: response.refreshToken,
                idToken: response.idToken,
                expiry: response.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) }
            )
            tokenStore.save(updated)
            tokens = updated
            account = response.idToken.flatMap { OIDCClient.account(from: $0) }
            connectionStatus = .unknown
        } catch {
            authError = error.localizedDescription
        }
    }

    func signOut() async {
        authError = nil
        if let current = tokens,
           let refreshToken = current.refreshToken,
           let issuer = URL(string: config.oidcIssuer.trimmingCharacters(in: .whitespacesAndNewlines)),
           let discovery = try? await oidcClient.discover(issuer: issuer) {
            await oidcClient.revoke(token: refreshToken, tokenTypeHint: "refresh_token", discovery: discovery, clientID: config.oidcClientID)
        }
        tokenStore.clear()
        tokens = nil
        account = nil
        connectionStatus = .unknown
    }

    private func freshAccessToken() async -> String? {
        guard let current = tokenStore.load() else { return nil }
        tokens = current
        if let expiry = current.expiry, expiry.timeIntervalSinceNow > 60 {
            return current.accessToken
        }
        guard let refreshToken = current.refreshToken,
              let issuer = URL(string: config.oidcIssuer.trimmingCharacters(in: .whitespacesAndNewlines)),
              let discovery = try? await oidcClient.discover(issuer: issuer),
              let response = try? await oidcClient.refresh(refreshToken: refreshToken, discovery: discovery, clientID: config.oidcClientID) else {
            return current.accessToken
        }
        let updated = OIDCTokens(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken ?? refreshToken,
            idToken: response.idToken ?? current.idToken,
            expiry: response.expiresIn.map { Date().addingTimeInterval(TimeInterval($0)) }
        )
        tokenStore.save(updated)
        tokens = updated
        if let idToken = updated.idToken, let decoded = OIDCClient.account(from: idToken) {
            account = decoded
        }
        return updated.accessToken
    }

    // MARK: - API client

    func authorizedClient() async -> APIClient? {
        guard let url = clusterURL() else { return nil }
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
        case .oidc:
            guard let token = await freshAccessToken() else { return nil }
            header = "Bearer \(token)"
        }
        return APIClient(baseURL: url, authHeader: header)
    }

    private func clusterURL() -> URL? {
        let trimmed = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty else {
            return nil
        }
        return url
    }

    // MARK: - Agent approvals

    /// Approvals reuse the push relay URL and token; there is no separate configuration.
    func approvalClient() -> ApprovalClient? {
        guard !config.pushRelayURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let token = relayToken()
        guard !token.isEmpty else { return nil }
        return ApprovalClient(baseURLString: config.pushRelayURL, token: token)
    }

    var canUseApprovals: Bool { approvalClient() != nil }

    func loadApprovals() async {
        if showsDemo {
            let all = SampleData.approvals
            approvals = all.filter { $0.status == "pending" && !$0.isOverdue }
            approvalHistory = all.filter { $0.status != "pending" || $0.isOverdue }
            approvalsError = nil
            return
        }
        guard let client = approvalClient() else {
            approvals = []
            approvalHistory = []
            approvalsError = nil
            return
        }
        do {
            let all = try await client.list(status: "all", limit: 50)
            approvals = all.filter { $0.status == "pending" && !$0.isOverdue }
            approvalHistory = all.filter { $0.status != "pending" || $0.isOverdue }
            approvalsError = nil
        } catch {
            approvalsError = error.localizedDescription
        }
    }

    /// Returns nil on success or a user-facing error message.
    func decideApproval(id: String, approve: Bool, reason: String? = nil) async -> String? {
        if showsDemo { return "Demo mode: decisions are read-only." }
        guard let client = approvalClient() else {
            return "Set the relay URL and token in Settings first."
        }
        do {
            _ = try await client.decide(id: id, approve: approve, reason: reason)
            await loadApprovals()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func checkConnection() async {
        connectionStatus = .checking
        guard let client = await authorizedClient() else {
            connectionStatus = .failed("Invalid base URL, or not signed in")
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
