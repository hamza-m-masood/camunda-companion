import Combine
import SwiftUI

/// The approval inbox: delegation requests from AI agents that are waiting for
/// a human decision, plus the history of everything already decided.
struct ApprovalsView: View {
    @EnvironmentObject private var appState: AppState

    @State private var hasLoaded = false
    @State private var isLoading = false
    @State private var busyApprovalId: String?
    @State private var selectedApproval: ApprovalRequest?
    @State private var actionError: String?
    @State private var showsActionError = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsHeader {
                    header
                }
                content
            }
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Approvals")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(isLoading)
                    .accessibilityLabel("Refresh")
                }
            }
            .task { await load() }
            .onReceive(NotificationCenter.default.publisher(for: .approvalsChanged)) { _ in
                Task { await load() }
            }
            .sheet(item: $selectedApproval) { approval in
                ApprovalDetailView(approval: liveApproval(for: approval))
            }
            .alert("Couldn't update request", isPresented: $showsActionError) {
                Button("OK", role: .cancel) { actionError = nil }
            } message: {
                Text(actionError ?? "Something went wrong. Try again.")
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(appState.approvals.count)")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(Brand.orange)
                    Text(appState.approvals.count == 1 ? "request waiting" : "requests waiting")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text("Agent delegation requests")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if appState.showsDemo {
                StatusPill("Demo data", tone: .blue)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 14)
    }

    private var showsHeader: Bool {
        if !hasLoaded { return false }
        if isLoading && appState.approvals.isEmpty && appState.approvalHistory.isEmpty { return false }
        if isNotConfigured { return false }
        if appState.approvalsError != nil && appState.approvals.isEmpty && appState.approvalHistory.isEmpty {
            return false
        }
        return true
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !hasLoaded || (isLoading && appState.approvals.isEmpty && appState.approvalHistory.isEmpty) {
            EmptyStateView(
                icon: "arrow.triangle.2.circlepath",
                title: "Loading approvals…",
                message: "Checking the push relay for agent delegation requests.",
                showsProgress: true
            )
        } else if isNotConfigured {
            EmptyStateView(
                icon: "bell.badge",
                title: "Connect the push relay",
                message: "Connect the push relay in Settings to receive agent approvals from your AI agents.",
                actionTitle: "Open Settings",
                action: { appState.requestedTab = 3 }
            )
        } else if let error = appState.approvalsError, appState.approvals.isEmpty, appState.approvalHistory.isEmpty {
            EmptyStateView(
                icon: "wifi.exclamationmark",
                title: "Can't load approvals",
                message: error,
                actionTitle: "Try again",
                action: { Task { await load() } }
            )
        } else if appState.approvals.isEmpty && appState.approvalHistory.isEmpty {
            EmptyStateView(
                icon: "checkmark.shield",
                title: "Nothing waiting",
                message: "When an AI agent asks to act on your behalf, the request lands here for you to approve or deny.",
                actionTitle: "Refresh",
                action: { Task { await load() } }
            )
        } else {
            approvalList
        }
    }

    private var isNotConfigured: Bool {
        if appState.showsDemo { return false }
        if !appState.canUseApprovals { return true }
        return appState.approvals.isEmpty && appState.approvalsError == nil && appState.approvalHistory.isEmpty
    }

    private var approvalList: some View {
        List {
            if let error = appState.approvalsError {
                ErrorBanner(message: error)
                    .cardListRow()
            }

            if appState.approvals.isEmpty {
                Text("Nothing waiting for you right now.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .cardListRow()
            } else {
                ForEach(appState.approvals) { approval in
                    ApprovalCard(
                        approval: approval,
                        isBusy: busyApprovalId == approval.id,
                        isDemo: appState.showsDemo,
                        onApprove: { Task { await decide(approval, approve: true, reason: nil) } },
                        onDeny: { Task { await decide(approval, approve: false, reason: nil) } }
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Brand.cornerRadius, style: .continuous))
                    .onTapGesture { selectedApproval = approval }
                    .cardListRow()
                }
            }

            if appState.showsDemo {
                Text("Demo data is read-only. Connect the push relay in Settings to approve or deny requests.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .cardListRow()
            }

            if !appState.approvalHistory.isEmpty {
                Section {
                    ForEach(appState.approvalHistory) { approval in
                        ApprovalHistoryRow(approval: approval)
                            .contentShape(RoundedRectangle(cornerRadius: Brand.cornerRadius, style: .continuous))
                            .onTapGesture { selectedApproval = approval }
                            .cardListRow()
                    }
                } header: {
                    SectionHeader(title: "History", subtitle: "Decided or expired requests")
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    // MARK: - Derived state

    private func liveApproval(for approval: ApprovalRequest) -> ApprovalRequest {
        if let current = appState.approvals.first(where: { $0.id == approval.id }) { return current }
        if let current = appState.approvalHistory.first(where: { $0.id == approval.id }) { return current }
        return approval
    }

    // MARK: - Loading

    @MainActor
    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer {
            isLoading = false
            hasLoaded = true
        }
        await appState.loadApprovals()
    }

    // MARK: - Actions

    @MainActor
    private func decide(_ approval: ApprovalRequest, approve: Bool, reason: String?) async {
        guard busyApprovalId == nil else { return }
        busyApprovalId = approval.id
        defer { busyApprovalId = nil }
        if let error = await appState.decideApproval(id: approval.id, approve: approve, reason: reason) {
            actionError = error
            showsActionError = true
        }
    }
}

// MARK: - Presentation helpers

/// Shared formatting helpers for the approval views.
enum ApprovalPresentation {
    /// `sparkles` for a caller without a recorded identity, `cpu` otherwise.
    static func agentSymbol(_ approval: ApprovalRequest) -> String {
        trimmed(approval.agentId) == nil ? "sparkles" : "cpu"
    }

    static func trimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func duration(_ minutes: Int?) -> String {
        guard let minutes else { return DisplayFormat.dash }
        return "\(minutes) min"
    }
}

// MARK: - Pending request card

/// A delegation request waiting for a decision. The title and agent are shown
/// beside the Approve / Deny buttons so neither action is taken blind.
private struct ApprovalCard: View {
    let approval: ApprovalRequest
    let isBusy: Bool
    let isDemo: Bool
    let onApprove: () -> Void
    let onDeny: () -> Void

    @State private var showsDenyConfirmation = false

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                header
                resourceLine
                if let justification = ApprovalPresentation.trimmed(approval.justification) {
                    Text(justification)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !approval.scopes.isEmpty {
                    ScopeChips(scopes: approval.scopes)
                }
                if let code = ApprovalPresentation.trimmed(approval.bindingCode) {
                    CodeCapsule(label: "Binding code", code: code)
                }
                footer
            }
        }
        .alert("Deny this request?", isPresented: $showsDenyConfirmation) {
            Button("Deny", role: .destructive) { onDeny() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(approval.agentName) will not be able to act on \(approval.resource).")
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(approval.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                HStack(spacing: 5) {
                    Image(systemName: ApprovalPresentation.agentSymbol(approval))
                    Text(approval.agentName)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(Brand.orange)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isBusy {
                ProgressView()
                    .padding(.top, 2)
            } else {
                StatusPill(approval.statusLabel)
            }
        }
    }

    private var resourceLine: some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.caption2)
            Text(approval.resource)
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(.secondary)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            expiryText
            Spacer(minLength: 0)
            Button {
                onApprove()
            } label: {
                Label("Approve", systemImage: "checkmark")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.green)
            .controlSize(.small)
            .disabled(isBusy || isDemo)
            .accessibilityLabel("Approve \(approval.title)")

            Button(role: .destructive) {
                showsDenyConfirmation = true
            } label: {
                Label("Deny", systemImage: "xmark")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(Brand.red)
            .controlSize(.small)
            .disabled(isBusy || isDemo)
            .accessibilityLabel("Deny \(approval.title)")
        }
    }

    private var expiryText: some View {
        Group {
            if let expires = approval.expiresDate {
                if expires > Date() {
                    Label(DateFormatting.countdown(until: expires), systemImage: "timer")
                        .foregroundStyle(StatusTone.amber.label)
                } else {
                    Label("expired", systemImage: "timer")
                        .foregroundStyle(StatusTone.red.label)
                }
            }
        }
        .font(.caption)
        .lineLimit(1)
    }
}

// MARK: - History row

/// A decided or expired request, shown in the History section.
private struct ApprovalHistoryRow: View {
    let approval: ApprovalRequest

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(approval.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        HStack(spacing: 5) {
                            Image(systemName: ApprovalPresentation.agentSymbol(approval))
                            Text(approval.agentName)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    StatusPill(approval.statusLabel)
                }

                HStack(spacing: 8) {
                    if let timeline = timelineText {
                        Text(timeline)
                    }
                    if let decidedBy = ApprovalPresentation.trimmed(approval.decidedBy) {
                        Text("by \(decidedBy)")
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if let reason = ApprovalPresentation.trimmed(approval.denyReason) {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
        }
    }

    private var timelineText: String? {
        if let decided = approval.decidedDate {
            return "Decided \(DateFormatting.relative(decided))"
        }
        if let expires = approval.expiresDate, expires <= Date() {
            return "Expired \(DateFormatting.relative(expires))"
        }
        return nil
    }
}
