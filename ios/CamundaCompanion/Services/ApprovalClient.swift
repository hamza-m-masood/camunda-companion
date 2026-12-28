import Foundation

/// Client for the approval endpoints of the push relay worker (`push-relay/`).
///
///   GET  /approvals?status=pending|all&limit=n   (Bearer RELAY_TOKEN)
///   POST /approvals/{id}/decision                (Bearer RELAY_TOKEN)
///
/// The relay URL and token are the ones already configured for push notifications
/// (`ClusterConfig.pushRelayURL` + Keychain `pushRelayToken`).
struct ApprovalClient {
    let baseURL: URL
    private let token: String
    private let session: URLSession

    init?(baseURLString: String, token: String) {
        var text = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.isEmpty, let url = URL(string: text), url.scheme != nil else { return nil }
        self.baseURL = url
        self.token = token
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: configuration)
    }

    /// Builds a client from the stored cluster configuration. Safe to call from a
    /// notification action handler where no `AppState` exists.
    static func fromStoredConfig() -> ApprovalClient? {
        guard let data = UserDefaults.standard.data(forKey: "cluster.config"),
              let config = try? JSONDecoder().decode(ClusterConfig.self, from: data),
              !config.pushRelayURL.isEmpty else {
            return nil
        }
        let token = KeychainStore().get(.pushRelayToken)
        guard !token.isEmpty else { return nil }
        return ApprovalClient(baseURLString: config.pushRelayURL, token: token)
    }

    func list(status: String = "pending", limit: Int = 50) async throws -> [ApprovalRequest] {
        guard let url = url("approvals", query: [
            URLQueryItem(name: "status", value: status),
            URLQueryItem(name: "limit", value: String(limit))
        ]) else { throw URLError(.badURL) }
        let data = try await send(request(url: url, method: "GET", body: nil))
        return try JSONDecoder().decode(ApprovalListResponse.self, from: data).items
    }

    @discardableResult
    func decide(id: String, approve: Bool, reason: String? = nil) async throws -> ApprovalRequest {
        guard let url = url("approvals/\(id)/decision") else { throw URLError(.badURL) }
        var body: [String: Any] = ["decision": approve ? "approve" : "deny"]
        if let reason, !reason.isEmpty { body["reason"] = reason }
        let data = try await send(request(url: url, method: "POST", body: body))
        return try JSONDecoder().decode(ApprovalRequest.self, from: data)
    }

    // MARK: - Transport

    private func url(_ path: String, query: [URLQueryItem] = []) -> URL? {
        var text = baseURL.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        guard var components = URLComponents(string: text + "/" + path) else { return nil }
        if !query.isEmpty { components.queryItems = query }
        return components.url
    }

    private func request(url: URL, method: String, body: [String: Any]?) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw ApprovalError(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }
}

struct ApprovalError: LocalizedError {
    let status: Int
    let body: String

    var errorDescription: String? {
        if body.isEmpty { return "Approval request failed (HTTP \(status))." }
        return "HTTP \(status): \(body.prefix(200))"
    }
}
