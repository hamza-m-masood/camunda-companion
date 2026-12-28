import Combine
import SwiftUI

// MARK: - Field model

/// A dropdown / radio choice decoded from a Camunda Form `values` entry.
struct FormOption: Identifiable, Equatable {
    let id: String
    let label: String
    let value: String
}

/// One input field flattened out of a Camunda Form (layout groups are unwrapped
/// by `CamundaForm.flatComponents`).
struct FormField: Identifiable {
    /// Stable identity for SwiftUI and for tracking which fields were edited.
    let id: String
    /// Process variable the value is submitted under; nil when the element has no key.
    let key: String?
    let type: String
    let label: String
    let description: String?
    let required: Bool
    let min: Double?
    let max: Double?
    let minLength: Int?
    let maxLength: Int?
    let options: [FormOption]
}

/// The value held for one field while the form is being filled in.
enum FormFieldValue: Equatable {
    case text(String)
    case flag(Bool)
    case date(Date)
}

// MARK: - Form state

/// Editable state for a rendered Camunda Form. Holds one value per field,
/// validates required fields and numeric bounds, and turns the result into the
/// `variables` dictionary `completeUserTask` expects.
final class FormState: ObservableObject {
    let fields: [FormField]

    @Published private(set) var values: [String: FormFieldValue] = [:]
    @Published private(set) var dirty: Set<String> = []

    init(form: CamundaForm, initialValues: [String: FormFieldValue] = [:]) {
        var built: [FormField] = []
        var initial: [String: FormFieldValue] = [:]

        let inputs = form.flatComponents.filter { CamundaForm.inputTypes.contains($0.type) }
        for (index, component) in inputs.enumerated() {
            let key = FormState.normalized(component.key)
            let field = FormField(
                id: "field-\(index)-\(key ?? "unnamed")",
                key: key,
                type: component.type,
                label: FormState.label(for: component, index: index),
                description: FormState.normalized(component.description),
                required: component.validate?.required ?? false,
                min: component.validate?.min,
                max: component.validate?.max,
                minLength: component.validate?.minLength,
                maxLength: component.validate?.maxLength,
                options: FormState.options(from: component.values)
            )
            built.append(field)

            var value = FormState.initialValue(for: component.type)
            if let key, let preset = initialValues[key] {
                value = preset
            }
            initial[field.id] = value
        }

        self.fields = built
        self.values = initial
    }

    // MARK: Values

    func value(for field: FormField) -> FormFieldValue {
        values[field.id] ?? FormState.initialValue(for: field.type)
    }

    func stringValue(for field: FormField) -> String {
        if case .text(let raw) = value(for: field) { return raw }
        return ""
    }

    func flagValue(for field: FormField) -> Bool {
        if case .flag(let flag) = value(for: field) { return flag }
        return false
    }

    func dateValue(for field: FormField) -> Date {
        if case .date(let date) = value(for: field) { return date }
        return Date()
    }

    // MARK: Bindings

    func stringBinding(for field: FormField) -> Binding<String> {
        Binding(
            get: { self.stringValue(for: field) },
            set: { self.update(.text($0), for: field) }
        )
    }

    func flagBinding(for field: FormField) -> Binding<Bool> {
        Binding(
            get: { self.flagValue(for: field) },
            set: { self.update(.flag($0), for: field) }
        )
    }

    func dateBinding(for field: FormField) -> Binding<Date> {
        Binding(
            get: { self.dateValue(for: field) },
            set: { self.update(.date($0), for: field) }
        )
    }

    // MARK: Validation

    /// True when every keyed field passes validation and can be submitted.
    var canSubmit: Bool {
        fields.filter { $0.key != nil }.allSatisfy { issue(for: $0) == nil }
    }

    /// Labels of fields that still block completion.
    var blockingLabels: [String] {
        fields
            .filter { $0.key != nil && issue(for: $0) != nil }
            .map { $0.label }
    }

    /// Message shown under a field once the user has edited it into an
    /// invalid state.
    func validationMessage(for field: FormField) -> String? {
        guard dirty.contains(field.id) else { return nil }
        return issue(for: field)
    }

    private func issue(for field: FormField) -> String? {
        switch field.type {
        case "checkbox":
            if field.required && !flagValue(for: field) { return "Required" }
            return nil

        case "number":
            let raw = stringValue(for: field).trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return field.required ? "Required" : nil }
            guard let number = FormState.parseNumber(raw) else { return "Enter a number" }
            if let min = field.min, number < min {
                return "Must be at least \(FormState.formatNumber(min))"
            }
            if let max = field.max, number > max {
                return "Must be at most \(FormState.formatNumber(max))"
            }
            return nil

        case "datetime", "date", "time":
            // Date pickers always hold a value, so there is nothing to validate.
            return nil

        default:
            let raw = stringValue(for: field).trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return field.required ? "Required" : nil }
            if let minLength = field.minLength, raw.count < minLength {
                return "Must be at least \(minLength) characters"
            }
            if let maxLength = field.maxLength, raw.count > maxLength {
                return "Must be at most \(maxLength) characters"
            }
            return nil
        }
    }

    // MARK: Variables

    /// Builds the `variables` payload for `completeUserTask`.
    func makeVariables() -> [String: Any] {
        var variables: [String: Any] = [:]
        for field in fields {
            guard let key = field.key else { continue }
            let current = value(for: field)
            switch field.type {
            case "number":
                if case .text(let raw) = current, let number = FormState.parseNumber(raw) {
                    variables[key] = number
                }
            case "checkbox":
                if case .flag(let flag) = current {
                    variables[key] = flag
                }
            case "datetime":
                if case .date(let date) = current {
                    variables[key] = FormState.isoDateTimeFormatter.string(from: date)
                }
            case "date":
                if case .date(let date) = current {
                    variables[key] = FormState.dateFormatter.string(from: date)
                }
            case "time":
                if case .date(let date) = current {
                    variables[key] = FormState.timeFormatter.string(from: date)
                }
            default:
                if case .text(let raw) = current {
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { variables[key] = trimmed }
                }
            }
        }
        return variables
    }

    // MARK: Mutation

    private func update(_ value: FormFieldValue, for field: FormField) {
        values[field.id] = value
        dirty.insert(field.id)
    }

    // MARK: Helpers

    private static func normalized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func label(for component: CamundaFormComponent, index: Int) -> String {
        if let label = normalized(component.label) { return label }
        if let key = normalized(component.key) { return key }
        return "Field \(index + 1)"
    }

    private static func options(from values: [CamundaFormValue]?) -> [FormOption] {
        guard let values, !values.isEmpty else { return [] }
        return values.enumerated().compactMap { index, value in
            guard let raw = normalized(value.value) else { return nil }
            let label = normalized(value.label) ?? raw
            return FormOption(id: "\(index)-\(raw)", label: label, value: raw)
        }
    }

    /// Date pickers cannot be empty, so date/time fields start at a sensible
    /// default (today, or now) and are always submitted with the form.
    private static func initialValue(for type: String) -> FormFieldValue {
        switch type {
        case "checkbox":
            return .flag(false)
        case "datetime":
            return .date(Date())
        case "date":
            return .date(Calendar.current.startOfDay(for: Date()))
        case "time":
            return .date(Date())
        default:
            return .text("")
        }
    }

    private static func parseNumber(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }

    private static func formatNumber(_ value: Double) -> String {
        if value.truncatingRemainder(dividingBy: 1) == 0,
           value >= -1_000_000_000,
           value <= 1_000_000_000 {
            return String(Int(value))
        }
        return String(value)
    }

    private static let isoDateTimeFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

// MARK: - Renderer

/// Renders the input components of a Camunda Form natively. Put it inside a
/// `Form` and keep the same `FormState` to read the variables on completion.
struct FormRenderer: View {
    @ObservedObject var state: FormState

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(state.fields) { field in
                FormFieldRow(field: field, state: state)
            }
            if !state.blockingLabels.isEmpty {
                Text("Still needed: \(state.blockingLabels.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(StatusTone.amber.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}

/// One labelled input with its description, required marker and validation
/// message.
private struct FormFieldRow: View {
    let field: FormField
    @ObservedObject var state: FormState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if field.type == "checkbox" {
                Toggle(isOn: state.flagBinding(for: field)) {
                    label
                }
                descriptionText
            } else {
                label
                descriptionText
                control
            }
            if let message = state.validationMessage(for: field) {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(StatusTone.red.label)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: some View {
        HStack(spacing: 4) {
            Text(field.label)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
            if field.required {
                Text("*")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.orange)
                    .accessibilityLabel("required")
            }
        }
    }

    @ViewBuilder
    private var descriptionText: some View {
        if let description = field.description {
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var control: some View {
        switch field.type {
        case "textfield":
            TextField("", text: state.stringBinding(for: field))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(field.label)

        case "textarea":
            TextEditor(text: state.stringBinding(for: field))
                .frame(minHeight: 96)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    Brand.background.opacity(0.6),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
                .accessibilityLabel(field.label)

        case "number":
            TextField("0", text: state.stringBinding(for: field))
                .textFieldStyle(.roundedBorder)
                .keyboardType(.decimalPad)
                .accessibilityLabel(field.label)

        case "radio", "select":
            Picker(field.label, selection: state.stringBinding(for: field)) {
                Text("Select an option").tag("")
                ForEach(field.options) { option in
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

        case "datetime":
            DatePicker(
                field.label,
                selection: state.dateBinding(for: field),
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.compact)
            .labelsHidden()

        case "date":
            DatePicker(field.label, selection: state.dateBinding(for: field), displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()

        case "time":
            DatePicker(field.label, selection: state.dateBinding(for: field), displayedComponents: .hourAndMinute)
                .datePickerStyle(.compact)
                .labelsHidden()

        default:
            EmptyView()
        }
    }
}

// MARK: - Demo preview

extension CamundaForm {
    /// Small bundled form used to preview native rendering in demo mode.
    static let demoPreview: CamundaForm = CamundaForm(
        components: [
            CamundaFormComponent(
                type: "radio",
                key: "invoiceDecision",
                label: "Decision",
                description: "Approve the supplier invoice or send it back to finance.",
                values: [
                    CamundaFormValue(label: "Approve payment", value: "approve"),
                    CamundaFormValue(label: "Reject", value: "reject")
                ],
                validate: CamundaFormValidation(required: true, min: nil, max: nil, minLength: nil, maxLength: nil),
                components: nil
            ),
            CamundaFormComponent(
                type: "number",
                key: "approvedAmount",
                label: "Approved amount (EUR)",
                description: "Optional cap for the payment.",
                values: nil,
                validate: CamundaFormValidation(required: false, min: 0, max: 250_000, minLength: nil, maxLength: nil),
                components: nil
            ),
            CamundaFormComponent(
                type: "textarea",
                key: "note",
                label: "Note for the agent",
                description: "Shown to the agent together with your decision.",
                values: nil,
                validate: CamundaFormValidation(required: false, min: nil, max: nil, minLength: nil, maxLength: 280),
                components: nil
            )
        ],
        type: "default"
    )
}
