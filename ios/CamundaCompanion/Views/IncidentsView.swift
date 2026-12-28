import SwiftUI

struct IncidentsView: View {
    @EnvironmentObject private var appState: AppState

    @State private var incidents: [Incident] = []
    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var busyKey: Int64?
    @State private var selectedIncident: Incident?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsHeader {
                    header
                }
                content
            }
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Incidents")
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
            .onChange(of: appState.tokens) { _, newValue in
                if newValue != nil { Task { await load() } }
            }
            .sheet(item: $selectedIncident) { selected in
                let current = liveIncident(for: selected)
                IncidentDetailView(
                    incident: current,
                    isBusy: busyKey == current.incidentKey,
                    isDemo: appState.showsDemo,
                    onResolve: { Task { await resolve(current) } }
                )
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(incidents.count)")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.orange)
                Text(incidents.count == 1 ? "active incident" : "active incidents")
                    .font(.subheadline.weight(.medium))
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
        if isLoading && incidents.isEmpty { return false }
        if isSignedOut { return false }
        if errorMessage != nil && incidents.isEmpty { return false }
        return true
    }

    private var isSignedOut: Bool {
        appState.config.authMode == .oidc && appState.tokens == nil && !appState.showsDemo
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if isSignedOut {
            EmptyStateView(
                icon: "person.crop.circle.badge.exclamationmark",
                title: "Not signed in",
                message: "Sign in with OIDC to load incidents.",
                actionTitle: "Sign in",
                action: { Task { await appState.signInWithOIDC() } }
            )
        } else if !hasLoaded || (isLoading && incidents.isEmpty) {
            EmptyStateView(
                icon: "arrow.triangle.2.circlepath",
                title: "Loading incidents…",
                message: "Checking your cluster for active incidents.",
                showsProgress: true
            )
        } else if let errorMessage = errorMessage, incidents.isEmpty {
            EmptyStateView(
                icon: "wifi.exclamationmark",
                title: "Can't load incidents",
                message: errorMessage,
                actionTitle: "Try again",
                action: { Task { await load() } }
            )
        } else if incidents.isEmpty {
            EmptyStateView(
                icon: "checkmark.seal",
                title: "No active incidents",
                message: "Every process is running smoothly. Tap Refresh to check again.",
                actionTitle: "Refresh",
                action: { Task { await load() } }
            )
        } else {
            incidentList
        }
    }

    private var incidentList: some View {
        List {
            if let errorMessage = errorMessage {
                ErrorBanner(message: errorMessage)
                    .cardListRow()
            }
            ForEach(incidents) { incident in
                IncidentCard(
                    incident: incident,
                    isBusy: busyKey == incident.incidentKey,
                    isDemo: appState.showsDemo,
                    onResolve: { Task { await resolve(incident) } }
                )
                .contentShape(RoundedRectangle(cornerRadius: Brand.cornerRadius, style: .continuous))
                .onTapGesture {
                    selectedIncident = incident
                }
                .cardListRow()
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        Task { await resolve(incident) }
                    } label: {
                        Label("Resolve", systemImage: "checkmark.seal.fill")
                    }
                    .tint(Brand.green)
                    .disabled(busyKey == incident.incidentKey || appState.showsDemo)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    // MARK: - Derived state

    private func liveIncident(for incident: Incident) -> Incident {
        incidents.first(where: { $0.incidentKey == incident.incidentKey }) ?? incident
    }

    // MARK: - Loading

    @MainActor
    private func load() async {
        defer { hasLoaded = true }
        if appState.showsDemo {
            incidents = SampleData.incidents
            errorMessage = nil
            return
        }
        if appState.config.authMode == .oidc && appState.tokens == nil {
            incidents = []
            errorMessage = nil
            return
        }
        guard let client = await appState.authorizedClient() else {
            errorMessage = "Invalid base URL"
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            incidents = try await client.searchIncidents()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Actions

    @MainActor
    private func resolve(_ incident: Incident) async {
        guard !appState.showsDemo else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = incident.incidentKey
        defer { busyKey = nil }
        do {
            try await client.resolveIncident(key: incident.incidentKey)
            if selectedIncident?.incidentKey == incident.incidentKey {
                selectedIncident = nil
            }
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Incident card

private struct IncidentCard: View {
    let incident: Incident
    let isBusy: Bool
    let isDemo: Bool
    let onResolve: () -> Void

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    StatusPill(incident.errorType ?? "Incident", tone: .red)
                    Spacer(minLength: 8)
                    if isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }

                if let message = incident.errorMessage, !message.isEmpty {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(metadata)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    if isBusy {
                        Text("Resolving…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button {
                        onResolve()
                    } label: {
                        Label("Resolve", systemImage: "checkmark.seal")
                    }
                    .buttonStyle(CompactButtonStyle())
                    .disabled(isBusy || isDemo)
                }
            }
        }
    }

    private var metadata: String {
        var parts: [String] = []
        if let state = incident.state, !state.isEmpty { parts.append(state) }
        if let elementId = incident.elementId, !elementId.isEmpty { parts.append("element: \(elementId)") }
        if let instance = incident.processInstanceKey { parts.append("instance: \(instance)") }
        return parts.joined(separator: " · ")
    }
}
