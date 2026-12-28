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
///
/// Shapes verified against the OpenAPI document shipped with Camunda 8.9 / 8.10:
/// `zeebe/gateway-protocol/src/main/proto/v2/rest-api.yaml` (operations `getTopology`,
/// `searchUserTasks`, `assignUserTask`, `unassignUserTask`, `completeUserTask`,
/// `searchIncidents`, `resolveIncident`).
final class APIClient {
    let baseURL: URL
    private let authHeader: String?
    private let session: URLSession

    init(baseURL: URL, authHeader: String?) {
        self.baseURL = APIClient.normalized(baseURL)
        self.authHeader = authHeader
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: configuration)
    }

    /// All paths are relative to `.../v2`; append it when the user typed a bare cluster URL
    /// (e.g. `http://localhost:8080` or `https://<host>`), otherwise every request 404s.
    static func normalized(_ url: URL) -> URL {
        var text = url.absoluteString
        while text.hasSuffix("/") { text.removeLast() }
        if !text.lowercased().hasSuffix("/v2") { text += "/v2" }
        return URL(string: text) ?? url
    }

    // MARK: - Endpoints

    /// `GET /topology` — operation `getTopology`. Response: `TopologyResponse`
    /// (brokers, clusterSize, partitionsCount, replicationFactor, gatewayVersion,
    /// lastCompletedChangeId, clusterId).
    func topology() async throws -> Topology {
        try await get("topology")
    }

    /// User task states that still need a human: everything that is not
    /// COMPLETED, CANCELED, CANCELING or FAILED.
    static let openUserTaskStates = ["CREATING", "CREATED", "ASSIGNING", "UPDATING", "COMPLETING"]

    /// `POST /user-tasks/search` — operation `searchUserTasks`.
    /// Body: `{ "filter": UserTaskFilter?, "sort": [...], "page": { "limit": n } }`;
    /// everything is optional, `page.limit` is int32 in 0...10000.
    /// `states` maps to `filter.state` using the advanced `$in` form, e.g.
    /// `["CREATED"]`. Allowed values (UserTaskStateEnum): CREATING, CREATED, ASSIGNING,
    /// UPDATING, COMPLETING, COMPLETED, CANCELING, CANCELED, FAILED.
    /// Defaults to the open states so terminal tasks never clutter the list; pass `nil`
    /// or an empty array to search every state.
    func searchUserTasks(limit: Int = 100, states: [String]? = APIClient.openUserTaskStates) async throws -> [UserTask] {
        var body: [String: Any] = ["page": ["limit": limit]]
        if let states, !states.isEmpty {
            body["filter"] = ["state": ["$in": states]]
        }
        let response: SearchResponse<UserTask> = try await post("user-tasks/search", body: body)
        return response.items
    }

    /// `POST /user-tasks/{userTaskKey}/assignment` — operation `assignUserTask`.
    /// Body: `{ "assignee": <non-empty string>, "allowOverride": bool?, "action": string? }`.
    /// `action` is free-form event metadata whose default is "assign" — 8.9/8.10 define no
    /// CLAIM/UNCLAIM/COMPLETE enum, so it is omitted here. `allowOverride` defaults to true
    /// (reassign); pass `false` to get a 409 instead of silently taking over a task someone
    /// else picked from the same queue. Unassigning is `DELETE /user-tasks/{key}/assignee`.
    func claimUserTask(key: Int64, assignee: String, allowOverride: Bool? = nil) async throws {
        var body: [String: Any] = ["assignee": assignee]
        if let allowOverride { body["allowOverride"] = allowOverride }
        try await postIgnoringResponse("user-tasks/\(key)/assignment", body: body)
    }

    /// `DELETE /user-tasks/{userTaskKey}/assignee` — operation `unassignUserTask`
    /// (no request body, 204 on success). This — not `/assignment` — is how a task is
    /// released back to its candidate groups.
    func unassignUserTask(key: Int64) async throws {
        try await deleteIgnoringResponse("user-tasks/\(key)/assignee")
    }

    /// `POST /user-tasks/{userTaskKey}/completion` — operation `completeUserTask`.
    /// Body: `{ "variables": { name: value, ... }, "action": string? }`, both optional;
    /// an empty `{}` body is valid (`requestBody.required: false`). `variables` is a flat
    /// JSON object of process variables, e.g. `["approved": true, "note": "ok"]`.
    func completeUserTask(key: Int64, variables: [String: Any] = [:], action: String? = nil) async throws {
        var body: [String: Any] = [:]
        if !variables.isEmpty { body["variables"] = variables }
        if let action { body["action"] = action }
        try await postIgnoringResponse("user-tasks/\(key)/completion", body: body)
    }

    /// `POST /incidents/search` — operation `searchIncidents`.
    /// Body: `{ "filter": IncidentFilter?, "sort": [...], "page": { "limit": n } }`.
    /// `filter.state` takes an IncidentStateEnum value directly (ACTIVE, MIGRATED, PENDING,
    /// RESOLVED, UNKNOWN) or an advanced filter object. Pass `state: nil` for all states.
    func searchIncidents(limit: Int = 50, state: String? = "ACTIVE") async throws -> [Incident] {
        var body: [String: Any] = ["page": ["limit": limit]]
        if let state, !state.isEmpty {
            body["filter"] = ["state": state]
        }
        let response: SearchResponse<Incident> = try await post("incidents/search", body: body)
        return response.items
    }

    /// `POST /incidents/{incidentKey}/resolution` — operation `resolveIncident`.
    /// Body: `{ "operationReference": int64? }`; the body itself is optional, so `{}` is
    /// valid. `operationReference` is a JSON number > 0, not a string key.
    func resolveIncident(key: Int64, operationReference: Int64? = nil) async throws {
        var body: [String: Any] = [:]
        if let operationReference { body["operationReference"] = operationReference }
        try await postIgnoringResponse("incidents/\(key)/resolution", body: body)
    }

    /// `GET /user-tasks/{userTaskKey}/form` — operation `getUserTaskForm` (Camunda 8.8+).
    /// Returns the linked Camunda Form, or `nil` when the task has no linked form (HTTP 204).
    /// Embedded forms are not supported by the API.
    func form(forUserTask key: Int64) async throws -> CamundaForm? {
        let data = try await send(makeRequest(method: "GET", path: "user-tasks/\(key)/form", body: nil))
        guard !data.isEmpty else { return nil }
        let result = try JSONDecoder().decode(FormResult.self, from: data)
        guard let schemaData = result.schema.data(using: .utf8) else { return nil }
        return try JSONDecoder().decode(CamundaForm.self, from: schemaData)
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

    private func deleteIgnoringResponse(_ path: String) async throws {
        _ = try await send(makeRequest(method: "DELETE", path: path, body: nil))
    }
}