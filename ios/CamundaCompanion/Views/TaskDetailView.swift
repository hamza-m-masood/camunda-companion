import SwiftUI

/// Detail sheet for a single user task: every field the API returns plus the
/// claim / unassign / complete actions.
struct TaskDetailView: View {
    let task: UserTask
    let isBusy: Bool
    let canClaim: Bool
    let isMine: Bool
    let isDemo: Bool
    let onClaim: () -> Void
    let onUnassign: () -> Void
    let onComplete: () -> Void

    @Environment(\.dismiss) private var dismiss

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
        }
    }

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
            onComplete()
        } label: {
            Label("Complete task", systemImage: "checkmark.circle.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(isBusy || isDemo)
    }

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
