import SwiftUI

/// Detail sheet for a single incident: the message, every identifier the API
/// returns and the resolve action.
struct IncidentDetailView: View {
    let incident: Incident
    let isBusy: Bool
    let isDemo: Bool
    let onResolve: () -> Void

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

                if let message = incident.errorMessage, !message.isEmpty {
                    Section {
                        Text(message)
                            .font(.subheadline)
                            .textSelection(.enabled)
                    } header: {
                        SectionHeader(title: "Error message")
                    }
                }

                Section {
                    DetailRow(title: "Incident key", value: String(incident.incidentKey), monospaced: true)
                    DetailRow(title: "State", value: incident.state ?? DisplayFormat.dash)
                    DetailRow(title: "Error type", value: incident.errorType ?? DisplayFormat.dash, monospaced: true)
                    DetailRow(title: "Element", value: incident.elementId ?? DisplayFormat.dash, monospaced: true)
                    DetailRow(title: "Element instance", value: DisplayFormat.key(incident.elementInstanceKey), monospaced: true)
                    DetailRow(title: "Process instance", value: DisplayFormat.key(incident.processInstanceKey), monospaced: true)
                    DetailRow(title: "Process definition", value: DisplayFormat.key(incident.processDefinitionKey), monospaced: true)
                    DetailRow(title: "Process definition ID", value: incident.processDefinitionId ?? DisplayFormat.dash)
                    DetailRow(title: "Created", value: DateFormatting.medium(incident.creationTime) ?? DisplayFormat.dash)
                } header: {
                    SectionHeader(title: "Details")
                }

                Section {
                    DetailRow(title: "Root process instance", value: DisplayFormat.key(incident.rootProcessInstanceKey), monospaced: true)
                    DetailRow(title: "Job key", value: DisplayFormat.key(incident.jobKey), monospaced: true)
                    DetailRow(title: "Tenant", value: incident.tenantId ?? DisplayFormat.dash)
                } header: {
                    SectionHeader(title: "Identifiers")
                }

                Section {
                    Button {
                        onResolve()
                    } label: {
                        Label("Resolve incident", systemImage: "checkmark.seal.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isBusy || isDemo)
                } header: {
                    SectionHeader(title: "Actions")
                } footer: {
                    if isDemo {
                        Text("Demo data is read-only. Connect a cluster to resolve incidents.")
                    }
                }
            }
            .navigationTitle("Incident")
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
            GradientIconBadge(systemName: "exclamationmark.triangle.fill", size: 52)
            VStack(alignment: .leading, spacing: 6) {
                Text(incident.errorType ?? "Incident")
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 8) {
                    StatusPill(incident.state ?? "ACTIVE", tone: .red)
                    if isBusy {
                        ProgressView()
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
