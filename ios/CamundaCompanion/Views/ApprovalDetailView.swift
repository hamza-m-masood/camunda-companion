import SwiftUI

/// Full delegation request: everything an agent asked for, the binding code
/// that ties the approval to that agent, and the approve / deny actions.
struct ApprovalDetailView: View {
    let approval: ApprovalRequest

    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var showsDenyPrompt = false
    @State private var denyReason = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    hero
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                requestSection

                if !approval.scopes.isEmpty {
                    Section {
                        ScopeChips(scopes: approval.scopes)
                            .padding(.vertical, 2)
                    } header: {
                        SectionHeader(title: "Scopes")
                    }
                }

                justificationSection

                if let code = ApprovalPresentation.trimmed(approval.bindingCode) {
                    bindingCodeSection(code)
                }

                if showsDecision {
                    decisionSection
                }

                actionsSection
            }
            .navigationTitle("Delegation request")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Deny this request?", isPresented: $showsDenyPrompt) {
                TextField("Reason (optional)", text: $denyReason)
                Button("Deny", role: .destructive) {
                    Task { await deny() }
                }
                Button("Cancel", role: .cancel) {
                    denyReason = ""
                }
            } message: {
                Text("\(approval.agentName) will not be able to act on your behalf for this request.")
            }
        }
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                GradientIconBadge(systemName: "checkmark.shield", size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(approval.title)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 5) {
                        Image(systemName: ApprovalPresentation.agentSymbol(approval))
                        Text(approval.agentName)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Brand.orange)
                    .lineLimit(1)
                    if let agentId = ApprovalPresentation.trimmed(approval.agentId) {
                        Text(agentId)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                StatusPill(approval.statusLabel)
                if approval.isPending && !approval.isOverdue, let expires = approval.expiresDate {
                    Label(DateFormatting.countdown(until: expires), systemImage: "timer")
                        .font(.caption)
                        .foregroundStyle(StatusTone.amber.label)
                }
                if isBusy {
                    ProgressView()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Sections

    private var requestSection: some View {
        Section {
            DetailRow(title: "Resource", value: approval.resource, monospaced: true)
            DetailRow(title: "Duration", value: ApprovalPresentation.duration(approval.durationMinutes))
            DetailRow(title: "Requested", value: dateText(approval.requestedDate))
            DetailRow(title: "Expires", value: expiryText)
        } header: {
            SectionHeader(title: "Request")
        }
    }

    private var justificationSection: some View {
        Section {
            if let justification = ApprovalPresentation.trimmed(approval.justification) {
                Text(justification)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No justification provided.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            SectionHeader(title: "Justification")
        }
    }

    private func bindingCodeSection(_ code: String) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(code)
                    .font(.system(.title2, design: .monospaced).weight(.bold))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Brand.orange.opacity(0.10),
                        in: RoundedRectangle(cornerRadius: Brand.smallCornerRadius, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Brand.smallCornerRadius, style: .continuous)
                            .strokeBorder(Brand.orange.opacity(0.30), lineWidth: 1)
                    )
                Text("The agent must present this code when it acts on your behalf.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        } header: {
            SectionHeader(title: "Binding code")
        }
    }

    private var decisionSection: some View {
        Section {
            if let decided = approval.decidedDate {
                DetailRow(title: "Decided", value: DateFormatting.medium(decided))
            }
            if let decidedBy = ApprovalPresentation.trimmed(approval.decidedBy) {
                DetailRow(title: "Decided by", value: decidedBy)
            }
            if let reason = ApprovalPresentation.trimmed(approval.denyReason) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Deny reason")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(reason)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
            if !hasDecisionMetadata {
                Text("Expired before a decision was recorded.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            SectionHeader(title: "Decision")
        }
    }

    @ViewBuilder
    private var actionsSection: some View {
        if canDecide {
            Section {
                if let errorMessage = errorMessage {
                    ErrorBanner(message: errorMessage)
                        .padding(.vertical, 2)
                }
                Button {
                    Task { await approve() }
                } label: {
                    Label("Approve", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(isBusy || appState.showsDemo)

                Button {
                    showsDenyPrompt = true
                } label: {
                    Label("Deny", systemImage: "xmark.circle")
                }
                .buttonStyle(DestructiveButtonStyle())
                .disabled(isBusy || appState.showsDemo)

                if isBusy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Sending decision…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeader(title: "Your decision")
            } footer: {
                if appState.showsDemo {
                    Text("Demo data is read-only. Connect the push relay in Settings to approve or deny requests.")
                } else {
                    Text("Approving lets \(approval.agentName) act on \(approval.resource) with the listed scopes.")
                }
            }
        }
    }

    // MARK: - Derived state

    private var canDecide: Bool {
        approval.isPending && !approval.isOverdue
    }

    private var showsDecision: Bool {
        !approval.isPending || approval.isOverdue
    }

    private var hasDecisionMetadata: Bool {
        approval.decidedDate != nil
            || ApprovalPresentation.trimmed(approval.decidedBy) != nil
            || ApprovalPresentation.trimmed(approval.denyReason) != nil
    }

    private var expiryText: String {
        guard let expires = approval.expiresDate else { return DisplayFormat.dash }
        let date = DateFormatting.medium(expires)
        if approval.isPending && !approval.isOverdue {
            return "\(date) · \(DateFormatting.countdown(until: expires))"
        }
        if approval.isOverdue {
            return "\(date) · expired"
        }
        return date
    }

    private func dateText(_ date: Date?) -> String {
        guard let date else { return DisplayFormat.dash }
        return DateFormatting.medium(date)
    }

    // MARK: - Actions

    @MainActor
    private func approve() async {
        guard !isBusy, !appState.showsDemo else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let error = await appState.decideApproval(id: approval.id, approve: true, reason: nil)
        if let error {
            errorMessage = error
        } else {
            dismiss()
        }
    }

    @MainActor
    private func deny() async {
        guard !isBusy, !appState.showsDemo else { return }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let trimmed = denyReason.trimmingCharacters(in: .whitespacesAndNewlines)
        let error = await appState.decideApproval(id: approval.id, approve: false, reason: trimmed.isEmpty ? nil : trimmed)
        if let error {
            errorMessage = error
        } else {
            dismiss()
        }
    }
}
