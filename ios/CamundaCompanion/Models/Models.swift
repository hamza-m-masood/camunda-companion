import Foundation

struct Topology: Decodable {
    struct Broker: Decodable {
        let nodeId: Int?
        let host: String?
        let port: Int?
        let version: String?
        let partitions: [Partition]?
    }

    struct Partition: Decodable {
        let partitionId: Int?
        let role: String?
        let health: String?
    }

    let clusterSize: Int?
    let partitionsCount: Int?
    let replicationFactor: Int?
    let gatewayVersion: String?
    let brokers: [Broker]?
}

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

    var id: Int64 { userTaskKey }
}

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

    var id: Int64 { incidentKey }
}

struct SearchResponse<Item: Decodable>: Decodable {
    struct Page: Decodable {
        let totalItems: Int?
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
