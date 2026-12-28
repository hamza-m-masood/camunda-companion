import Foundation

/// Envelope returned by `GET /v2/user-tasks/{userTaskKey}/form` (Camunda 8.8+).
/// `schema` is the Camunda Form JSON document serialized as a string.
struct FormResult: Decodable {
    let formKey: String?
    let formId: String?
    let schema: String
    let version: Int?
    let tenantId: String?
}

/// Camunda Form JSON schema (subset used for native rendering).
/// https://docs.camunda.io/docs/components/modeler/forms/form-element-library/forms-element-library/
struct CamundaForm: Decodable {
    let components: [CamundaFormComponent]?
    let type: String?

    /// Top-level components plus components nested in layout groups, in declaration order.
    var flatComponents: [CamundaFormComponent] {
        (components ?? []).flatMap { component in
            if component.type == "group", let nested = component.components { return nested }
            return [component]
        }
    }

    /// Component types rendered as inputs by the app.
    static let inputTypes: Set<String> = [
        "textfield", "textarea", "number", "checkbox", "radio", "select", "datetime", "date", "time"
    ]
}

struct CamundaFormComponent: Decodable {
    let type: String
    let key: String?
    let label: String?
    let description: String?
    let values: [CamundaFormValue]?
    let validate: CamundaFormValidation?
    let components: [CamundaFormComponent]?
}

struct CamundaFormValue: Decodable {
    let label: String?
    let value: String?
}

struct CamundaFormValidation: Decodable {
    let required: Bool?
    let min: Double?
    let max: Double?
    let minLength: Int?
    let maxLength: Int?
}
