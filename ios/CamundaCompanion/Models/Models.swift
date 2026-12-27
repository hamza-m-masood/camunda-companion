import Foundation

// MARK: - Key decoding

/// Camunda serialises 64-bit keys as JSON strings: `keys.yaml#/LongKey` is
/// "Zeebe Engine resource key (Java long serialized as string)" with
/// `type: string, pattern: ^-?[0-9]+$`, so a search response contains
/// `{"userTaskKey": "2251799813685260"}` rather than a JSON number.
/// Accept both the string form returned by 8.9/8.10 and a bare number so the models also
/// decode against older gateways and hand-written fixtures.
private func decodeKey<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) throws -> Int64 {
    if let number = try? container.decode(Int64.self, forKey: key) { return number }
    if let text = try? container.decode(String.self, forKey: key), let number = Int64(text) { return number }
    throw DecodingError.typeMismatch(Int64.self, DecodingError.Context(
        codingPath: container.codingPath + [key],
        debugDescription: "Expected a 64-bit key encoded as a decimal string or a number"
    ))
}

private func decodeKeyIfPresent<K: CodingKey>(_ container: KeyedDecodingContainer<K>, _ key: K) throws -> Int64? {
    guard container.contains(key) else { return nil }
    if try container.decodeNil(forKey: key) { return nil }
    return try decodeKey(container, key)
}

// MARK: - Topology

struct Topology: Decodable {
    struct Broker: Decodable {
        let nodeId: Int?
        let host: String?
        let port: Int?
        let version: String?
        let partitions: [Partition]?
        /// Added in 8.10 — unique across zones, replaces `nodeId` (now deprecated) there.
        let brokerId: String?
    }

    struct Partition: Decodable {
        let partitionId: Int?
        let role: String?
        let health: String?
        /// Added in 8.10: unknown | joining | active | leaving | recovering | learner.
        let state: String?
    }

    let clusterSize: Int?
    let partitionsCount: Int?
    let replicationFactor: Int?
    let gatewayVersion: String?
    let brokers: [Broker]?
    /// Added in 8.9.
    let clusterId: String?
    let lastCompletedChangeId: String?
}

// MARK: - User task

struct UserTask: Decodable, Identifiable {
    let userTaskKey: Int64
    let name: String?
    let state: String?
    let assignee: String?
    let elementId: String?
    let processInstanceKey: Int64?
    let processName: String?
    let creationDate: String?
    let dueDate: String?
    let followUpDate: String?
    let candidateGroups: [String]?

    // Remaining `UserTaskResult` fields. Defaults keep the memberwise initializer used by
    // SampleData source-compatible.
    var candidateUsers: [String]? = nil
    var processDefinitionId: String? = nil
    var elementInstanceKey: Int64? = nil
    var processDefinitionKey: Int64? = nil
    var rootProcessInstanceKey: Int64? = nil
    var completionDate: String? = nil
    var priority: Int? = nil
    var tenantId: String? = nil
    var formKey: Int64? = nil
    var processDefinitionVersion: Int? = nil
    var customHeaders: [String: String]? = nil
    var externalFormReference: String? = nil
    var tags: [String]? = nil
    /// Added in 8.10.
    var businessId: String? = nil

    var id: Int64 { userTaskKey }
}

extension UserTask {
    private enum CodingKeys: String, CodingKey {
        case userTaskKey, name, state, assignee, elementId, processInstanceKey, processName
        case creationDate, dueDate, followUpDate, candidateGroups
        case candidateUsers, processDefinitionId, elementInstanceKey, processDefinitionKey
        case rootProcessInstanceKey, completionDate, priority, tenantId, formKey, businessId
        case processDefinitionVersion, customHeaders, externalFormReference, tags
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        userTaskKey = try decodeKey(container, .userTaskKey)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        assignee = try container.decodeIfPresent(String.self, forKey: .assignee)
        elementId = try container.decodeIfPresent(String.self, forKey: .elementId)
        processInstanceKey = try decodeKeyIfPresent(container, .processInstanceKey)
        processName = try container.decodeIfPresent(String.self, forKey: .processName)
        creationDate = try container.decodeIfPresent(String.self, forKey: .creationDate)
        dueDate = try container.decodeIfPresent(String.self, forKey: .dueDate)
        followUpDate = try container.decodeIfPresent(String.self, forKey: .followUpDate)
        candidateGroups = try container.decodeIfPresent([String].self, forKey: .candidateGroups)
        candidateUsers = try container.decodeIfPresent([String].self, forKey: .candidateUsers)
        processDefinitionId = try container.decodeIfPresent(String.self, forKey: .processDefinitionId)
        elementInstanceKey = try decodeKeyIfPresent(container, .elementInstanceKey)
        processDefinitionKey = try decodeKeyIfPresent(container, .processDefinitionKey)
        rootProcessInstanceKey = try decodeKeyIfPresent(container, .rootProcessInstanceKey)
        completionDate = try container.decodeIfPresent(String.self, forKey: .completionDate)
        priority = try container.decodeIfPresent(Int.self, forKey: .priority)
        tenantId = try container.decodeIfPresent(String.self, forKey: .tenantId)
        formKey = try decodeKeyIfPresent(container, .formKey)
        processDefinitionVersion = try container.decodeIfPresent(Int.self, forKey: .processDefinitionVersion)
        customHeaders = try container.decodeIfPresent([String: String].self, forKey: .customHeaders)
        externalFormReference = try container.decodeIfPresent(String.self, forKey: .externalFormReference)
        tags = try container.decodeIfPresent([String].self, forKey: .tags)
        businessId = try container.decodeIfPresent(String.self, forKey: .businessId)
    }
}

// MARK: - Incident

struct Incident: Decodable, Identifiable {
    let incidentKey: Int64
    let processDefinitionKey: Int64?
    let processInstanceKey: Int64?
    let elementId: String?
    let errorType: String?
    let errorMessage: String?
    let state: String?
    let creationTime: String?
    let jobKey: Int64?

    // Remaining `IncidentResult` fields.
    var elementInstanceKey: Int64? = nil
    var processDefinitionId: String? = nil
    var rootProcessInstanceKey: Int64? = nil
    var tenantId: String? = nil

    var id: Int64 { incidentKey }
}

extension Incident {
    private enum CodingKeys: String, CodingKey {
        case incidentKey, processDefinitionKey, processInstanceKey, elementId, errorType
        case errorMessage, state, creationTime, jobKey
        case elementInstanceKey, processDefinitionId, rootProcessInstanceKey, tenantId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        incidentKey = try decodeKey(container, .incidentKey)
        processDefinitionKey = try decodeKeyIfPresent(container, .processDefinitionKey)
        processInstanceKey = try decodeKeyIfPresent(container, .processInstanceKey)
        elementId = try container.decodeIfPresent(String.self, forKey: .elementId)
        errorType = try container.decodeIfPresent(String.self, forKey: .errorType)
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        creationTime = try container.decodeIfPresent(String.self, forKey: .creationTime)
        jobKey = try decodeKeyIfPresent(container, forKey: .jobKey)
        elementInstanceKey = try decodeKeyIfPresent(container, .elementInstanceKey)
        processDefinitionId = try container.decodeIfPresent(String.self, forKey: .processDefinitionId)
        rootProcessInstanceKey = try decodeKeyIfPresent(container, .rootProcessInstanceKey)
        tenantId = try container.decodeIfPresent(String.self, forKey: .tenantId)
    }
}

// MARK: - Search envelope

struct SearchResponse<Item: Decodable>: Decodable {
    struct Page: Decodable {
        let totalItems: Int?
        let hasMoreTotalItems: Bool?
        let startCursor: String?
        let endCursor: String?
    }

    let items: [Item]
    let page: Page?

    private enum CodingKeys: String, CodingKey {
        case items
        case page
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decodeIfPresent([Item].self, forKey: .items) ?? []
        page = try? container.decodeIfPresent(Page.self, forKey: .page)
    }
}