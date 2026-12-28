import SwiftUI

struct TasksView: View {
    private enum TaskFilter: Hashable {
        case all
        case mine
    }

    @EnvironmentObject private var appState: AppState

    @State private var tasks: [UserTask] = []
    @State private var isLoading = false
    @State private var hasLoaded = false
    @State private var errorMessage: String?
    @State private var busyKey: Int64?
    @State private var filter: TaskFilter = .all
    @State private var selectedTask: UserTask?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsHeader {
                    header
                }
                if showsFilterPicker {
                    filterPicker
                }
                content
            }
            .background(Brand.background.ignoresSafeArea())
            .navigationTitle("Tasks")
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
            .onChange(of: appState.currentUserIdentity) { _, newValue in
                if newValue == nil { filter = .all }
            }
            .sheet(item: $selectedTask) { selected in
                let current = liveTask(for: selected)
                TaskDetailView(
                    task: current,
                    isBusy: busyKey == current.userTaskKey,
                    canClaim: canClaim(current),
                    isMine: isMine(current),
                    isDemo: appState.showsDemo,
                    onClaim: { Task { await claim(current) } },
                    onUnassign: { Task { await unassign(current) } },
                    onComplete: { variables in Task { await complete(current, variables: variables) } }
                )
            }
        }
    }

    // MARK: - Header + filter

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(visibleTasks.count)")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(Brand.orange)
                Text(headerCaption)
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
        .padding(.bottom, showsFilterPicker ? 10 : 14)
    }

    private var headerCaption: String {
        switch filter {
        case .all:
            return visibleTasks.count == 1 ? "open task" : "open tasks"
        case .mine:
            return "assigned to you"
        }
    }

    private var filterPicker: some View {
        Picker("Filter tasks", selection: $filter) {
            Text("All").tag(TaskFilter.all)
            Text("Mine").tag(TaskFilter.mine)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var showsFilterPicker: Bool {
        hasLoaded && appState.currentUserIdentity != nil
    }

    private var showsHeader: Bool {
        if !hasLoaded { return false }
        if isLoading && tasks.isEmpty { return false }
        if isSignedOut { return false }
        if errorMessage != nil && tasks.isEmpty { return false }
        return true
    }

    private var isSignedOut: Bool {
        appState.config.authMode == .oidc && appState.tokens == nil && !appState.showsDemo
    }

    private var visibleTasks: [UserTask] {
        guard filter == .mine, let identity = appState.currentUserIdentity else { return tasks }
        let needle = identity.lowercased()
        return tasks.filter {
            let assignee = ($0.assignee ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return assignee.lowercased() == needle
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if isSignedOut {
            EmptyStateView(
                icon: "person.crop.circle.badge.exclamationmark",
                title: "Not signed in",
                message: "Sign in with OIDC to load your tasks.",
                actionTitle: "Sign in",
                action: { Task { await appState.signInWithOIDC() } }
            )
        } else if !hasLoaded || (isLoading && tasks.isEmpty) {
            EmptyStateView(
                icon: "arrow.triangle.2.circlepath",
                title: "Loading tasks…",
                message: "Fetching open user tasks from your cluster.",
                showsProgress: true
            )
        } else if let errorMessage = errorMessage, tasks.isEmpty {
            EmptyStateView(
                icon: "wifi.exclamationmark",
                title: "Can't load tasks",
                message: errorMessage,
                actionTitle: "Try again",
                action: { Task { await load() } }
            )
        } else if tasks.isEmpty {
            EmptyStateView(
                icon: "checkmark.circle",
                title: "No open tasks",
                message: "You're all caught up. Tap Refresh to check again.",
                actionTitle: "Refresh",
                action: { Task { await load() } }
            )
        } else if visibleTasks.isEmpty {
            EmptyStateView(
                icon: "person.crop.circle",
                title: "Nothing assigned to you",
                message: "Switch to All to see every open task.",
                actionTitle: "Show all",
                action: { filter = .all }
            )
        } else {
            taskList
        }
    }

    private var taskList: some View {
        List {
            if let errorMessage = errorMessage {
                ErrorBanner(message: errorMessage)
                    .cardListRow()
            }
            ForEach(visibleTasks) { task in
                Button {
                    selectedTask = task
                } label: {
                    TaskCard(
                        task: task,
                        isBusy: busyKey == task.userTaskKey,
                        isMine: isMine(task)
                    )
                }
                .buttonStyle(.plain)
                .cardListRow()
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    if canClaim(task) {
                        Button {
                            Task { await claim(task) }
                        } label: {
                            Label("Claim", systemImage: "hand.raised.fill")
                        }
                        .tint(Brand.orange)
                        .disabled(busyKey == task.userTaskKey || appState.showsDemo)
                    } else if isMine(task) {
                        Button {
                            Task { await unassign(task) }
                        } label: {
                            Label("Unassign", systemImage: "person.crop.circle.badge.minus")
                        }
                        .tint(Brand.slate)
                        .disabled(busyKey == task.userTaskKey || appState.showsDemo)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        Task { await complete(task) }
                    } label: {
                        Label("Complete", systemImage: "checkmark.circle.fill")
                    }
                    .tint(Brand.green)
                    .disabled(busyKey == task.userTaskKey || appState.showsDemo)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await load() }
    }

    // MARK: - Derived state

    private func liveTask(for task: UserTask) -> UserTask {
        tasks.first(where: { $0.userTaskKey == task.userTaskKey }) ?? task
    }

    private func isMine(_ task: UserTask) -> Bool {
        guard let identity = appState.currentUserIdentity else { return false }
        let assignee = (task.assignee ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return !assignee.isEmpty && assignee.caseInsensitiveCompare(identity) == .orderedSame
    }

    private func canClaim(_ task: UserTask) -> Bool {
        let unassigned = (task.assignee ?? "").isEmpty
        return unassigned && !appState.config.username.isEmpty && task.state == "CREATED"
    }

    private var claimAssignee: String {
        let username = appState.config.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !username.isEmpty { return username }
        return appState.currentUserIdentity ?? ""
    }

    // MARK: - Loading

    @MainActor
    private func load() async {
        defer { hasLoaded = true }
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

    // MARK: - Actions

    @MainActor
    private func claim(_ task: UserTask) async {
        guard !appState.showsDemo else { return }
        let assignee = claimAssignee
        guard !assignee.isEmpty else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = task.userTaskKey
        defer { busyKey = nil }
        do {
            try await client.claimUserTask(key: task.userTaskKey, assignee: assignee)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func unassign(_ task: UserTask) async {
        guard !appState.showsDemo else { return }
        guard isMine(task) else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = task.userTaskKey
        defer { busyKey = nil }
        do {
            try await client.unassignUserTask(key: task.userTaskKey)
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func complete(_ task: UserTask, variables: [String: Any] = [:]) async {
        guard !appState.showsDemo else { return }
        guard let client = await appState.authorizedClient() else { return }
        busyKey = task.userTaskKey
        defer { busyKey = nil }
        do {
            try await client.completeUserTask(key: task.userTaskKey, variables: variables)
            if selectedTask?.userTaskKey == task.userTaskKey {
                selectedTask = nil
            }
            await load()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Task card

private struct TaskCard: View {
    let task: UserTask
    let isBusy: Bool
    let isMine: Bool

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if let processName = task.processName, !processName.isEmpty {
                            Label(processName, systemImage: "square.stack.3d.up")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    if isBusy {
                        ProgressView()
                            .padding(.top, 2)
                    } else {
                        StatusPill(task.state ?? "CREATED")
                    }
                }

                HStack(spacing: 14) {
                    Label(assigneeText, systemImage: isMine ? "person.fill" : "person")
                        .foregroundStyle(isMine ? Brand.orange : Color.secondary)
                    if let dueText = dueText {
                        Label(dueText, systemImage: "calendar")
                            .foregroundStyle(overdue ? StatusTone.red.label : Color.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .font(.caption)
                .lineLimit(1)
            }
        }
    }

    private var title: String {
        if let name = task.name, !name.isEmpty { return name }
        return "Task \(task.userTaskKey)"
    }

    private var assigneeText: String {
        let assignee = (task.assignee ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if assignee.isEmpty { return "Unassigned" }
        return isMine ? "You" : assignee
    }

    private var dueText: String? {
        DateFormatting.medium(task.dueDate)
    }

    private var overdue: Bool {
        DateFormatting.isOverdue(task.dueDate)
    }
}
