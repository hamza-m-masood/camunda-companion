import SwiftUI

struct IncidentsView: View {
    @EnvironmentObject private var appState: AppState

    @State private var incidents: [Incident] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var busyKey: Int64?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Incidents")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task { await load() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(isLoading)
                    }
                }
                .task { await load() }
                .onChange(of: appState.tokens) { _, newValue in
                    if newValue != nil { Task { await load() } }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && incidents.isEmpty {
            ProgressView("Loading incidents…")
        } else if appState.config.authMode == .oidc && appState.tokens == nil && !appState.showsDemo {
            VStack(spacing: 16) {
                ContentUnavailableView("Not signed in", systemImage: "person.crop.circle.badge.exclamationmark", description: Text("Sign in with OIDC to load incidents."))
                Button("Sign in") {
                    Task { await appState.signInWithOIDC() }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if let errorMessage, incidents.isEmpty {
            ContentUnavailableView("Can't load incidents", systemImage: "wifi.exclamationmark", description: Text(errorMessage))
        } else if incidents.isEmpty {
            ContentUnavailableView("No active incidents", systemImage: "checkmark.seal", description: Text("Pull to refresh."))
        } else {
            List {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(incidents) { incident in
                    IncidentRow(
                        incident: incident,
                        isBusy: busyKey == incident.incidentKey,
                        onResolve: { Task { await resolve(incident) } }
                    )
                }
            }
            .refreshable { await load() }
        }
    }

    @MainActor
    private func load() async {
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

    @MainActor
    private func resolve(_ incident: Incident) async {
        guard !appState.showsDemo else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = incident.incidentKey
        defer { busyKey = nil }
        do {
            try await client.resolveIncident(key: incident.incidentKey)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct IncidentRow: View {
    let incident: Incident
    let isBusy: Bool
    let onResolve: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(incident.errorType ?? "Incident")
                    .font(.headline)
                Spacer()
                if isBusy { ProgressView() }
            }
            if let message = incident.errorMessage, !message.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .lineLimit(3)
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Resolve", action: onResolve)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isBusy)
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let state = incident.state { parts.append(state) }
        if let elementId = incident.elementId, !elementId.isEmpty { parts.append("element: \(elementId)") }
        if let instance = incident.processInstanceKey { parts.append("instance: \(instance)") }
        return parts.joined(separator: " · ")
    }
}
