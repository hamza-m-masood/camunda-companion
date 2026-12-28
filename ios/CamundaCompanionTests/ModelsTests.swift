import Foundation
import XCTest
@testable import CamundaCompanion

final class ModelsTests: XCTestCase {

    // MARK: - Helpers

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    // MARK: - UserTask

    func testDecodesUserTaskFromStringKeys() throws {
        let json = #"""
        {
          "userTaskKey": "2251799813685260",
          "name": "Review invoice",
          "state": "CREATED",
          "assignee": "demo",
          "elementId": "Task_Approve",
          "processInstanceKey": "2251799813685250",
          "processName": "Invoice approval",
          "creationDate": "2026-01-02T03:04:05.678+0000",
          "dueDate": "2026-01-03T03:04:05.678+0000",
          "followUpDate": null,
          "candidateGroups": ["finance", "managers"],
          "candidateUsers": ["alice", "bob"],
          "processDefinitionId": "invoice-approval",
          "elementInstanceKey": "2251799813685255",
          "processDefinitionKey": "2251799813685000",
          "rootProcessInstanceKey": "2251799813685250",
          "completionDate": null,
          "priority": 50,
          "tenantId": "<default>",
          "formKey": "2251799813685300",
          "processDefinitionVersion": 3,
          "customHeaders": { "x-region": "eu" },
          "externalFormReference": "form-1",
          "tags": ["urgent"],
          "businessId": "INV-42"
        }
        """#
        let task = try decode(UserTask.self, json)

        XCTAssertEqual(task.userTaskKey, 2251799813685260)
        XCTAssertEqual(task.id, 2251799813685260)
        XCTAssertEqual(task.name, "Review invoice")
        XCTAssertEqual(task.state, "CREATED")
        XCTAssertEqual(task.assignee, "demo")
        XCTAssertEqual(task.elementId, "Task_Approve")
        XCTAssertEqual(task.processInstanceKey, 2251799813685250)
        XCTAssertEqual(task.processName, "Invoice approval")
        XCTAssertEqual(task.creationDate, "2026-01-02T03:04:05.678+0000")
        XCTAssertEqual(task.dueDate, "2026-01-03T03:04:05.678+0000")
        XCTAssertNil(task.followUpDate)
        XCTAssertEqual(task.candidateGroups, ["finance", "managers"])
        XCTAssertEqual(task.candidateUsers, ["alice", "bob"])
        XCTAssertEqual(task.processDefinitionId, "invoice-approval")
        XCTAssertEqual(task.elementInstanceKey, 2251799813685255)
        XCTAssertEqual(task.processDefinitionKey, 2251799813685000)
        XCTAssertEqual(task.rootProcessInstanceKey, 2251799813685250)
        XCTAssertNil(task.completionDate)
        XCTAssertEqual(task.priority, 50)
        XCTAssertEqual(task.tenantId, "<default>")
        XCTAssertEqual(task.formKey, 2251799813685300)
        XCTAssertEqual(task.processDefinitionVersion, 3)
        XCTAssertEqual(task.customHeaders, ["x-region": "eu"])
        XCTAssertEqual(task.externalFormReference, "form-1")
        XCTAssertEqual(task.tags, ["urgent"])
        XCTAssertEqual(task.businessId, "INV-42")
    }

    func testDecodesUserTaskFromNumericKeys() throws {
        let json = #"""
        {
          "userTaskKey": 2251799813685260,
          "name": "Approve order",
          "state": "CREATING",
          "processInstanceKey": 2251799813685250,
          "elementInstanceKey": 2251799813685255,
          "processDefinitionKey": 2251799813685000,
          "rootProcessInstanceKey": 2251799813685250,
          "formKey": 1234
        }
        """#
        let task = try decode(UserTask.self, json)

        XCTAssertEqual(task.userTaskKey, 2251799813685260)
        XCTAssertEqual(task.name, "Approve order")
        XCTAssertEqual(task.state, "CREATING")
        XCTAssertEqual(task.processInstanceKey, 2251799813685250)
        XCTAssertEqual(task.elementInstanceKey, 2251799813685255)
        XCTAssertEqual(task.processDefinitionKey, 2251799813685000)
        XCTAssertEqual(task.rootProcessInstanceKey, 2251799813685250)
        XCTAssertEqual(task.formKey, 1234)
        XCTAssertNil(task.assignee)
        XCTAssertNil(task.dueDate)
        XCTAssertNil(task.candidateGroups)
        XCTAssertNil(task.completionDate)
        XCTAssertNil(task.tags)
        XCTAssertNil(task.businessId)
    }

    func testDecodesUserTaskWithOnlyRequiredKey() throws {
        let task = try decode(UserTask.self, #"{"userTaskKey":"42"}"#)

        XCTAssertEqual(task.userTaskKey, 42)
        XCTAssertEqual(task.id, 42)
        XCTAssertNil(task.name)
        XCTAssertNil(task.state)
        XCTAssertNil(task.assignee)
        XCTAssertNil(task.elementId)
        XCTAssertNil(task.processInstanceKey)
        XCTAssertNil(task.processName)
        XCTAssertNil(task.creationDate)
        XCTAssertNil(task.dueDate)
        XCTAssertNil(task.followUpDate)
        XCTAssertNil(task.candidateGroups)
        XCTAssertNil(task.candidateUsers)
        XCTAssertNil(task.processDefinitionId)
        XCTAssertNil(task.elementInstanceKey)
        XCTAssertNil(task.processDefinitionKey)
        XCTAssertNil(task.rootProcessInstanceKey)
        XCTAssertNil(task.completionDate)
        XCTAssertNil(task.priority)
        XCTAssertNil(task.tenantId)
        XCTAssertNil(task.formKey)
        XCTAssertNil(task.processDefinitionVersion)
        XCTAssertNil(task.customHeaders)
        XCTAssertNil(task.externalFormReference)
        XCTAssertNil(task.tags)
        XCTAssertNil(task.businessId)
    }

    func testRejectsUserTaskWithMissingOrInvalidKey() {
        XCTAssertThrowsError(try decode(UserTask.self, #"{"name":"No key"}"#))
        XCTAssertThrowsError(try decode(UserTask.self, #"{"userTaskKey":"not-a-number"}"#))
        XCTAssertThrowsError(try decode(UserTask.self, #"{"userTaskKey":null}"#))
    }

    // MARK: - Incident

    func testDecodesIncidentWithStringKeysAnd89Fields() throws {
        let json = #"""
        {
          "incidentKey": "2251799813685260",
          "processDefinitionKey": "2251799813685000",
          "processInstanceKey": "2251799813685250",
          "elementId": "Task_Approve",
          "errorType": "JOB_NO_RETRIES",
          "errorMessage": "No retries left for job",
          "state": "ACTIVE",
          "creationTime": "2026-01-02T03:04:05.678+0000",
          "jobKey": "2251799813685270",
          "elementInstanceKey": "2251799813685255",
          "processDefinitionId": "invoice-approval",
          "rootProcessInstanceKey": "2251799813685251",
          "tenantId": "<default>"
        }
        """#
        let incident = try decode(Incident.self, json)

        XCTAssertEqual(incident.incidentKey, 2251799813685260)
        XCTAssertEqual(incident.id, 2251799813685260)
        XCTAssertEqual(incident.processDefinitionKey, 2251799813685000)
        XCTAssertEqual(incident.processInstanceKey, 2251799813685250)
        XCTAssertEqual(incident.elementId, "Task_Approve")
        XCTAssertEqual(incident.errorType, "JOB_NO_RETRIES")
        XCTAssertEqual(incident.errorMessage, "No retries left for job")
        XCTAssertEqual(incident.state, "ACTIVE")
        XCTAssertEqual(incident.creationTime, "2026-01-02T03:04:05.678+0000")
        XCTAssertEqual(incident.jobKey, 2251799813685270)
        XCTAssertEqual(incident.elementInstanceKey, 2251799813685255)
        XCTAssertEqual(incident.processDefinitionId, "invoice-approval")
        XCTAssertEqual(incident.rootProcessInstanceKey, 2251799813685251)
        XCTAssertEqual(incident.tenantId, "<default>")
    }

    func testDecodesIncidentWithOnlyRequiredKey() throws {
        let incident = try decode(Incident.self, #"{"incidentKey":"7"}"#)

        XCTAssertEqual(incident.incidentKey, 7)
        XCTAssertEqual(incident.id, 7)
        XCTAssertNil(incident.processDefinitionKey)
        XCTAssertNil(incident.processInstanceKey)
        XCTAssertNil(incident.elementId)
        XCTAssertNil(incident.errorType)
        XCTAssertNil(incident.errorMessage)
        XCTAssertNil(incident.state)
        XCTAssertNil(incident.creationTime)
        XCTAssertNil(incident.jobKey)
        XCTAssertNil(incident.elementInstanceKey)
        XCTAssertNil(incident.processDefinitionId)
        XCTAssertNil(incident.rootProcessInstanceKey)
        XCTAssertNil(incident.tenantId)
    }

    // MARK: - SearchResponse

    func testDecodesSearchResponseWithItemsAndPage() throws {
        let json = #"""
        {
          "items": [
            {
              "userTaskKey": "2251799813685260",
              "name": "Review invoice",
              "state": "CREATED",
              "processInstanceKey": "2251799813685250"
            },
            {
              "userTaskKey": 2251799813685261,
              "name": "Approve order",
              "state": "ASSIGNING"
            }
          ],
          "page": {
            "totalItems": 42,
            "hasMoreTotalItems": true,
            "startCursor": "start-cursor",
            "endCursor": "end-cursor"
          }
        }
        """#
        let response = try decode(SearchResponse<UserTask>.self, json)

        XCTAssertEqual(response.items.count, 2)
        XCTAssertEqual(response.items[0].userTaskKey, 2251799813685260)
        XCTAssertEqual(response.items[0].name, "Review invoice")
        XCTAssertEqual(response.items[0].state, "CREATED")
        XCTAssertEqual(response.items[0].processInstanceKey, 2251799813685250)
        XCTAssertEqual(response.items[1].userTaskKey, 2251799813685261)
        XCTAssertEqual(response.items[1].name, "Approve order")
        XCTAssertEqual(response.items[1].state, "ASSIGNING")
        XCTAssertNil(response.items[1].processInstanceKey)
        XCTAssertEqual(response.page?.totalItems, 42)
        XCTAssertEqual(response.page?.hasMoreTotalItems, true)
        XCTAssertEqual(response.page?.startCursor, "start-cursor")
        XCTAssertEqual(response.page?.endCursor, "end-cursor")
    }

    func testDecodesSearchResponseWithMissingPage() throws {
        let withItems = try decode(SearchResponse<UserTask>.self, #"{"items":[{"userTaskKey":"1","name":"Only task"}]}"#)
        XCTAssertEqual(withItems.items.count, 1)
        XCTAssertEqual(withItems.items[0].userTaskKey, 1)
        XCTAssertEqual(withItems.items[0].name, "Only task")
        XCTAssertNil(withItems.items[0].candidateGroups)
        XCTAssertNil(withItems.page)

        let empty = try decode(SearchResponse<UserTask>.self, "{}")
        XCTAssertTrue(empty.items.isEmpty)
        XCTAssertNil(empty.page)

        let partialPage = try decode(SearchResponse<UserTask>.self, #"{"items":[],"page":{"totalItems":0,"hasMoreTotalItems":false}}"#)
        XCTAssertTrue(partialPage.items.isEmpty)
        XCTAssertEqual(partialPage.page?.totalItems, 0)
        XCTAssertEqual(partialPage.page?.hasMoreTotalItems, false)
        XCTAssertNil(partialPage.page?.startCursor)
        XCTAssertNil(partialPage.page?.endCursor)
    }

    // MARK: - Topology

    func testDecodesTopologyWithClusterMetadataAndNestedPartitions() throws {
        let json = #"""
        {
          "clusterId": "cluster-1",
          "lastCompletedChangeId": "2251799813685249",
          "clusterSize": 3,
          "partitionsCount": 3,
          "replicationFactor": 3,
          "gatewayVersion": "8.9.0",
          "brokers": [
            {
              "nodeId": 0,
              "host": "zeebe-0.example.com",
              "port": 26501,
              "version": "8.9.0",
              "brokerId": "zone-a-0",
              "partitions": [
                { "partitionId": 1, "role": "LEADER", "health": "HEALTHY", "state": "leader" },
                { "partitionId": 2, "role": "FOLLOWER", "health": "HEALTHY", "state": "follower" }
              ]
            }
          ]
        }
        """#
        let topology = try decode(Topology.self, json)

        XCTAssertEqual(topology.clusterId, "cluster-1")
        XCTAssertEqual(topology.lastCompletedChangeId, "2251799813685249")
        XCTAssertEqual(topology.clusterSize, 3)
        XCTAssertEqual(topology.partitionsCount, 3)
        XCTAssertEqual(topology.replicationFactor, 3)
        XCTAssertEqual(topology.gatewayVersion, "8.9.0")

        let brokers = try XCTUnwrap(topology.brokers)
        XCTAssertEqual(brokers.count, 1)
        let broker = brokers[0]
        XCTAssertEqual(broker.nodeId, 0)
        XCTAssertEqual(broker.host, "zeebe-0.example.com")
        XCTAssertEqual(broker.port, 26501)
        XCTAssertEqual(broker.version, "8.9.0")
        XCTAssertEqual(broker.brokerId, "zone-a-0")

        let partitions = try XCTUnwrap(broker.partitions)
        XCTAssertEqual(partitions.count, 2)
        XCTAssertEqual(partitions[0].partitionId, 1)
        XCTAssertEqual(partitions[0].role, "LEADER")
        XCTAssertEqual(partitions[0].health, "HEALTHY")
        XCTAssertEqual(partitions[0].state, "leader")
        XCTAssertEqual(partitions[1].partitionId, 2)
        XCTAssertEqual(partitions[1].role, "FOLLOWER")
        XCTAssertEqual(partitions[1].health, "HEALTHY")
        XCTAssertEqual(partitions[1].state, "follower")
    }

    func testDecodesEmptyTopology() throws {
        let topology = try decode(Topology.self, "{}")
        XCTAssertNil(topology.clusterId)
        XCTAssertNil(topology.lastCompletedChangeId)
        XCTAssertNil(topology.clusterSize)
        XCTAssertNil(topology.partitionsCount)
        XCTAssertNil(topology.replicationFactor)
        XCTAssertNil(topology.gatewayVersion)
        XCTAssertNil(topology.brokers)
    }

    // MARK: - 64-bit keys

    func testDecodesKeysLargerThanInt32() throws {
        let stringMax = try decode(UserTask.self, #"{"userTaskKey":"9223372036854775807"}"#)
        XCTAssertEqual(stringMax.userTaskKey, Int64.max)

        let numeric = try decode(
            UserTask.self,
            #"{"userTaskKey":4294967296,"processInstanceKey":4294967297,"elementInstanceKey":4294967298,"formKey":4294967299}"#
        )
        XCTAssertEqual(numeric.userTaskKey, 4294967296)
        XCTAssertEqual(numeric.processInstanceKey, 4294967297)
        XCTAssertEqual(numeric.elementInstanceKey, 4294967298)
        XCTAssertEqual(numeric.formKey, 4294967299)

        let incident = try decode(Incident.self, #"{"incidentKey":"9223372036854775807","jobKey":"9223372036854775806"}"#)
        XCTAssertEqual(incident.incidentKey, Int64.max)
        XCTAssertEqual(incident.jobKey, 9223372036854775806)
    }
}
