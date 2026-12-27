import SwiftUI

struct TasksView: View {
    @EnvironmentObject private var appState: AppState

    @State private var tasks: [UserTask] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var busyKey: Int64?

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Tasks")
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
        if isLoading && tasks.isEmpty {
            ProgressView("Loading tasks…")
        } else if appState.config.authMode == .oidc && appState.tokens == nil && !appState.showsDemo {
            VStack(spacing: 16) {
                ContentUnavailableView("Not signed in", systemImage: "person.crop.circle.badge.exclamationmark", description: Text("Sign in with OIDC to load your tasks."))
                Button("Sign in") {
                    Task { await appState.signInWithOIDC() }
                }
                .buttonStyle(.borderedProminent)
            }
        } else if let errorMessage, tasks.isEmpty {
            ContentUnavailableView("Can't load tasks", systemImage: "wifi.exclamationmark", description: Text(errorMessage))
        } else if tasks.isEmpty {
            ContentUnavailableView("No open tasks", systemImage: "checkmark.circle", description: Text("Pull to refresh."))
        } else {
            List {
                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                ForEach(tasks) { task in
                    TaskRow(
                        task: task,
                        isBusy: busyKey == task.userTaskKey,
                        canClaim: canClaim(task),
                        onClaim: { Task { await claim(task) } },
                        onComplete: { Task { await complete(task) } }
                    )
                }
            }
            .refreshable { await load() }
        }
    }

    private func canClaim(_ task: UserTask) -> Bool {
        let unassigned = (task.assignee ?? "").isEmpty
        return unassigned && !appState.config.username.isEmpty && task.state == "CREATED"
    }

    @MainActor
    private func load() async {
        if appState.showsDemo {
            tasks = SampleData.tasks
            errorMessage = nil
            AppGroup.storePending(names: SampleData.tasks.map { $0.name ?? "Task" })
            return
        }
        if appState.config.authMode == .oidc && appState.tokens == nil {
            tasks = []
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
            tasks = try await client.searchUserTasks()
            errorMessage = nil
            AppGroup.storePending(names: tasks.map { $0.name ?? "Task \($0.userTaskKey)" })
            await LiveActivityController.sync(count: tasks.count, topTaskName: tasks.first?.name)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func claim(_ task: UserTask) async {
        guard !appState.showsDemo else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = task.userTaskKey
        defer { busyKey = nil }
        do {
            try await client.claimUserTask(key: task.userTaskKey, assignee: appState.config.username)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func complete(_ task: UserTask) async {
        guard !appState.showsDemo else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = task.userTaskKey
        defer { busyKey = nil }
        do {
            try await client.completeUserTask(key: task.userTaskKey)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct TaskRow: View {
    let task: UserTask
    let isBusy: Bool
    let canClaim: Bool
    let onClaim: () -> Void
    let onComplete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(task.name ?? "Task \(task.userTaskKey)")
                    .font(.headline)
                Spacer()
                if isBusy { ProgressView() }
            }
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                if canClaim {
                    Button("Claim", action: onClaim)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Button("Complete", action: onComplete)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .disabled(isBusy)
        }
        .padding(.vertical, 4)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let state = task.state { parts.append(state) }
        if let assignee = task.assignee, !assignee.isEmpty {
            parts.append("assignee: \(assignee)")
        } else {
            parts.append("unassigned")
        }
        if let processName = task.processName, !processName.isEmpty { parts.append(processName) }
        return parts.joined(separator: " · ")
    }
}
