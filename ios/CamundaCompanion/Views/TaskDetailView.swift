import SwiftUI

/// Detail sheet for a single user task: every field the API returns, the task's
/// linked Camunda Form rendered natively, and the claim / unassign / complete
/// actions.
struct TaskDetailView: View {
    let task: UserTask
    let isBusy: Bool
    let canClaim: Bool
    let isMine: Bool
    let isDemo: Bool
    let onClaim: () -> Void
    let onUnassign: () -> Void
    let onComplete: ([String: Any]) -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var formState: FormState?
    @State private var isLoadingForm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    header
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                Section {
                    DetailRow(title: "Task key", value: String(task.userTaskKey), monospaced: true)
                    DetailRow(title: "Element", value: task.elementId ?? DisplayFormat.dash, monospaced: true)
                    DetailRow(title: "Process", value: task.processName ?? DisplayFormat.dash)
                    DetailRow(title: "Assignee", value: assigneeText)
                    DetailRow(title: "Candidate groups", value: DisplayFormat.list(task.candidateGroups))
                    DetailRow(title: "Created", value: DateFormatting.medium(task.creationDate) ?? DisplayFormat.dash)
                    DetailRow(title: "Due", value: DateFormatting.medium(task.dueDate) ?? DisplayFormat.dash)
                    DetailRow(title: "Follow-up", value: DateFormatting.medium(task.followUpDate) ?? DisplayFormat.dash)
                    DetailRow(title: "Priority", value: priorityText)
                    DetailRow(title: "Process instance", value: DisplayFormat.key(task.processInstanceKey), monospaced: true)
                } header: {
                    SectionHeader(title: "Details")
                }

                formSection

                Section {
                    actions
                } header: {
                    SectionHeader(title: "Actions")
                } footer: {
                    if isDemo {
                        Text("Demo data is read-only. Connect a cluster to claim or complete tasks.")
                    }
                }
            }
            .navigationTitle("Task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: task.userTaskKey) {
                await loadForm()
            }
        }
    }

    // MARK: - Linked form

    @ViewBuilder
    private var formSection: some View {
        if let formState = formState, !formState.fields.isEmpty {
            Section {
                FormRenderer(state: formState)
                    .disabled(isDemo)
            } header: {
                SectionHeader(
                    title: isDemo ? "Form preview" : "Form",
                    subtitle: isDemo ? "Sample Camunda Form rendered natively" : "Fields this task needs before it can complete"
                )
            } footer: {
                if isDemo {
                    Text("Preview only. Connect a cluster to load the task's own form.")
                }
            }
        } else if isLoadingForm {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Loading form…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            } header: {
                SectionHeader(title: "Form")
            }
        }
    }

    @MainActor
    private func loadForm() async {
        if isDemo {
            if formState == nil, showsDemoFormPreview {
                formState = FormState(
                    form: .demoPreview,
                    initialValues: ["invoiceDecision": .text("approve")]
                )
            }
            return
        }
        guard formState == nil else { return }
        isLoadingForm = true
        defer { isLoadingForm = false }

        guard let client = await appState.authorizedClient() else { return }
        guard let form = try? await client.form(forUserTask: task.userTaskKey) else { return }
        let loaded = FormState(form: form)
        guard !loaded.fields.isEmpty else { return }
        formState = loaded
    }

    /// The bundled demo form mirrors the invoice task, so it is previewed on
    /// that task rather than on every demo task.
    private var showsDemoFormPreview: Bool {
        (task.name ?? "").lowercased().contains("invoice")
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            GradientIconBadge(systemName: "checklist", size: 52)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    StatusPill(task.state ?? "CREATED")
                    if isBusy {
                        ProgressView()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        if canClaim {
            Button {
                onClaim()
            } label: {
                Label("Claim task", systemImage: "hand.raised.fill")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(isBusy || isDemo)
        }
        if isMine {
            Button {
                onUnassign()
            } label: {
                Label("Unassign", systemImage: "person.crop.circle.badge.minus")
            }
            .buttonStyle(SecondaryButtonStyle())
            .disabled(isBusy || isDemo)
        }
        Button {
            onComplete(formState?.makeVariables() ?? [:])
        } label: {
            Label("Complete task", systemImage: "checkmark.circle.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isBusy || isDemo || isLoadingForm || !formIsValid)
    }

    /// A task without a form (or whose form could not be loaded) can always be
    /// completed with plain, empty variables.
    private var formIsValid: Bool {
        guard let formState = formState, !formState.fields.isEmpty else { return true }
        return formState.canSubmit
    }

    // MARK: - Derived text

    private var title: String {
        if let name = task.name, !name.isEmpty { return name }
        return "Task \(task.userTaskKey)"
    }

    private var assigneeText: String {
        let assignee = (task.assignee ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if assignee.isEmpty { return "Unassigned" }
        return isMine ? "\(assignee) (you)" : assignee
    }

    private var priorityText: String {
        guard let priority = task.priority else { return DisplayFormat.dash }
        return String(priority)
    }
}
