import Foundation
import XCTest
@testable import CamundaCompanion

final class CamundaFormTests: XCTestCase {

    // MARK: - Helpers

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private let fullFormJSON = #"""
    {
      "type": "default",
      "id": "Form_InvoiceApproval",
      "components": [
        {
          "type": "textfield",
          "key": "invoiceNumber",
          "label": "Invoice number",
          "description": "As printed on the supplier invoice",
          "validate": { "required": true, "minLength": 3, "maxLength": 20 }
        },
        {
          "type": "number",
          "key": "amount",
          "label": "Amount",
          "validate": { "required": true, "min": 0.01, "max": 100000 }
        },
        {
          "type": "checkbox",
          "key": "urgent",
          "label": "Urgent"
        },
        {
          "type": "radio",
          "key": "costCenter",
          "label": "Cost center",
          "values": [
            { "label": "Operations", "value": "ops" },
            { "label": "Finance", "value": "fin" }
          ],
          "validate": { "required": true }
        },
        {
          "type": "select",
          "key": "approver",
          "label": "Approver",
          "values": [
            { "label": "Alice", "value": "alice" },
            { "label": "Bob", "value": "bob" }
          ]
        },
        {
          "type": "textarea",
          "key": "note",
          "label": "Note",
          "validate": { "maxLength": 500 }
        },
        {
          "type": "datetime",
          "key": "dueDate",
          "label": "Due date"
        },
        {
          "type": "group",
          "label": "Nested details",
          "components": [
            {
              "type": "textfield",
              "key": "nestedOne",
              "label": "Nested one"
            },
            {
              "type": "checkbox",
              "key": "nestedTwo",
              "label": "Nested two"
            }
          ]
        }
      ]
    }
    """#

    // MARK: - Form schema decoding

    func testDecodesFormAndFlattensGroupsInOrder() throws {
        let form = try decode(CamundaForm.self, fullFormJSON)

        XCTAssertEqual(form.type, "default")
        XCTAssertEqual(form.components?.count, 8)

        let flattened = form.flatComponents
        XCTAssertEqual(flattened.count, 9, "group is replaced by its two nested components")
        XCTAssertFalse(flattened.contains { $0.type == "group" })
        XCTAssertEqual(
            flattened.compactMap { $0.key },
            [
                "invoiceNumber", "amount", "urgent", "costCenter", "approver", "note", "dueDate",
                "nestedOne", "nestedTwo"
            ]
        )
        XCTAssertEqual(flattened.suffix(2).map { $0.type }, ["textfield", "checkbox"])
    }

    func testDecodesComponentValidationAndValues() throws {
        let form = try decode(CamundaForm.self, fullFormJSON)

        let textfield = try XCTUnwrap(form.flatComponents.first { $0.key == "invoiceNumber" })
        XCTAssertEqual(textfield.type, "textfield")
        XCTAssertEqual(textfield.label, "Invoice number")
        XCTAssertEqual(textfield.description, "As printed on the supplier invoice")
        XCTAssertEqual(textfield.validate?.required, true)
        XCTAssertEqual(textfield.validate?.minLength, 3)
        XCTAssertEqual(textfield.validate?.maxLength, 20)
        XCTAssertNil(textfield.validate?.min)
        XCTAssertNil(textfield.validate?.max)
        XCTAssertNil(textfield.values)
        XCTAssertNil(textfield.components)

        let number = try XCTUnwrap(form.flatComponents.first { $0.key == "amount" })
        XCTAssertEqual(number.type, "number")
        XCTAssertEqual(number.validate?.required, true)
        XCTAssertEqual(number.validate?.min ?? 0, 0.01, accuracy: 0.0001)
        XCTAssertEqual(number.validate?.max ?? 0, 100000, accuracy: 0.0001)
        XCTAssertNil(number.validate?.minLength)

        let checkbox = try XCTUnwrap(form.flatComponents.first { $0.key == "urgent" })
        XCTAssertEqual(checkbox.type, "checkbox")
        XCTAssertNil(checkbox.validate)
        XCTAssertNil(checkbox.values)

        let radio = try XCTUnwrap(form.flatComponents.first { $0.key == "costCenter" })
        XCTAssertEqual(radio.type, "radio")
        XCTAssertEqual(radio.validate?.required, true)
        let radioValues = try XCTUnwrap(radio.values)
        XCTAssertEqual(radioValues.count, 2)
        XCTAssertEqual(radioValues[0].label, "Operations")
        XCTAssertEqual(radioValues[0].value, "ops")
        XCTAssertEqual(radioValues[1].label, "Finance")
        XCTAssertEqual(radioValues[1].value, "fin")

        let select = try XCTUnwrap(form.flatComponents.first { $0.key == "approver" })
        XCTAssertEqual(select.type, "select")
        XCTAssertEqual(select.values?.compactMap { $0.value }, ["alice", "bob"])
        XCTAssertNil(select.validate)

        let textarea = try XCTUnwrap(form.flatComponents.first { $0.key == "note" })
        XCTAssertEqual(textarea.type, "textarea")
        XCTAssertEqual(textarea.validate?.maxLength, 500)
        XCTAssertNil(textarea.validate?.required)

        let datetime = try XCTUnwrap(form.flatComponents.first { $0.key == "dueDate" })
        XCTAssertEqual(datetime.type, "datetime")
        XCTAssertEqual(datetime.label, "Due date")
        XCTAssertNil(datetime.validate)

        let group = try XCTUnwrap(form.components?.last)
        XCTAssertEqual(group.type, "group")
        XCTAssertEqual(group.label, "Nested details")
        let nested = try XCTUnwrap(group.components)
        XCTAssertEqual(nested.count, 2)
        XCTAssertEqual(nested[0].key, "nestedOne")
        XCTAssertEqual(nested[1].key, "nestedTwo")
    }

    func testInputTypes() {
        let expected: Set<String> = [
            "textfield", "textarea", "number", "checkbox", "radio", "select", "datetime", "date", "time"
        ]
        XCTAssertEqual(CamundaForm.inputTypes, expected)
        XCTAssertFalse(CamundaForm.inputTypes.contains("group"))
        XCTAssertFalse(CamundaForm.inputTypes.contains("button"))
        XCTAssertFalse(CamundaForm.inputTypes.contains("unknown"))
        XCTAssertFalse(CamundaForm.inputTypes.contains("unknown-widget"))
    }

    func testDecodesSingleComponentFormWithoutValidation() throws {
        let json = #"""
        {
          "components": [
            {
              "type": "checkbox",
              "key": "confirm",
              "label": "I confirm the details"
            }
          ]
        }
        """#
        let form = try decode(CamundaForm.self, json)

        XCTAssertNil(form.type)
        XCTAssertEqual(form.components?.count, 1)
        let component = try XCTUnwrap(form.flatComponents.first)
        XCTAssertEqual(component.type, "checkbox")
        XCTAssertEqual(component.key, "confirm")
        XCTAssertEqual(component.label, "I confirm the details")
        XCTAssertNil(component.description)
        XCTAssertNil(component.validate)
        XCTAssertNil(component.validate?.required)
        XCTAssertNil(component.values)
        XCTAssertNil(component.components)
    }

    func testDecodesEmptyForm() throws {
        let form = try decode(CamundaForm.self, "{}")
        XCTAssertNil(form.components)
        XCTAssertNil(form.type)
        XCTAssertTrue(form.flatComponents.isEmpty)
    }

    // MARK: - FormResult envelope

    func testDecodesFormResultAndNestedSchema() throws {
        let schema = #"{"type":"default","components":[{"type":"textfield","key":"customerName","label":"Customer name","validate":{"required":true,"minLength":2}}]}"#
        let envelope: [String: Any] = [
            "formKey": "2251799813685300",
            "formId": "invoice-approval-form",
            "schema": schema,
            "version": 4,
            "tenantId": "<default>"
        ]
        let data = try JSONSerialization.data(withJSONObject: envelope)
        let result = try JSONDecoder().decode(FormResult.self, from: data)

        XCTAssertEqual(result.formKey, "2251799813685300")
        XCTAssertEqual(result.formId, "invoice-approval-form")
        XCTAssertEqual(result.schema, schema)
        XCTAssertEqual(result.version, 4)
        XCTAssertEqual(result.tenantId, "<default>")

        let form = try JSONDecoder().decode(CamundaForm.self, from: Data(result.schema.utf8))
        XCTAssertEqual(form.type, "default")
        XCTAssertEqual(form.flatComponents.count, 1)
        let component = try XCTUnwrap(form.flatComponents.first)
        XCTAssertEqual(component.type, "textfield")
        XCTAssertEqual(component.key, "customerName")
        XCTAssertEqual(component.validate?.required, true)
        XCTAssertEqual(component.validate?.minLength, 2)
    }

    func testDecodesFormResultWithOptionalFieldsMissing() throws {
        let json = #"""
        {
          "schema": "{\"components\":[{\"type\":\"textfield\",\"key\":\"only\"}]}"
        }
        """#
        let result = try decode(FormResult.self, json)

        XCTAssertNil(result.formKey)
        XCTAssertNil(result.formId)
        XCTAssertNil(result.version)
        XCTAssertNil(result.tenantId)
        XCTAssertEqual(result.schema, "{\"components\":[{\"type\":\"textfield\",\"key\":\"only\"}]}")

        let form = try JSONDecoder().decode(CamundaForm.self, from: Data(result.schema.utf8))
        XCTAssertEqual(form.flatComponents.count, 1)
        XCTAssertEqual(form.flatComponents.first?.key, "only")
    }

    func testFormResultRequiresSchema() {
        XCTAssertThrowsError(try decode(FormResult.self, #"{"formKey":"2251799813685300","formId":"form","version":1}"#))
    }
}
