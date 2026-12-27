import Foundation

struct APIError: LocalizedError {
    let status: Int
    let body: String

    var errorDescription: String? {
        if body.isEmpty { return "Request failed with HTTP \(status)." }
        return "HTTP \(status): \(body.prefix(300))"
    }
}

/// Thin client for the Camunda 8 Orchestration Cluster REST API (v2).
final class APIClient {
    let baseURL: URL
    private let authHeader: String?
    private let session: URLSession

    init(baseURL: URL, authHeader: String?) {
        self.baseURL = baseURL
        self.authHeader = authHeader
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: configuration)
    }

    // MARK: - Endpoints

    func topology() async throws -> Topology {
        try await get("topology")
    }

    func searchUserTasks(limit: Int = 50) async throws -> [UserTask] {
        let response: SearchResponse<UserTask> = try await post(
            "user-tasks/search",
            body: ["page": ["limit": limit]]
        )
        return response.items
    }

    func claimUserTask(key: Int64, assignee: String) async throws {
        try await postIgnoringResponse(
            "user-tasks/\(key)/assignment",
            body: ["assignee": assignee, "action": "CLAIM"]
        )
    }

    func completeUserTask(key: Int64) async throws {
        try await postIgnoringResponse("user-tasks/\(key)/completion", body: [:])
    }

    func searchIncidents(limit: Int = 50) async throws -> [Incident] {
        let response: SearchResponse<Incident> = try await post(
            "incidents/search",
            body: ["filter": ["state": "ACTIVE"], "page": ["limit": limit]]
        )
        return response.items
    }

    func resolveIncident(key: Int64) async throws {
        try await postIgnoringResponse("incidents/\(key)/resolution", body: [:])
    }

    // MARK: - Transport

    private func makeRequest(method: String, path: String, body: [String: Any]?) throws -> URLRequest {
        var base = baseURL.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/" + path) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let authHeader {
            request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        }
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
            throw APIError(status: http.statusCode, body: String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let data = try await send(makeRequest(method: "GET", path: path, body: nil))
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func post<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        let data = try await send(makeRequest(method: "POST", path: path, body: body))
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func postIgnoringResponse(_ path: String, body: [String: Any]) async throws {
        _ = try await send(makeRequest(method: "POST", path: path, body: body))
    }
}
