import Combine
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var appLock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !appState.isConfigured {
                ConnectionSettingsView(isOnboarding: true)
            } else if appState.showsDemo || !appState.requireFaceID || appLock.isUnlocked {
                MainTabView()
            } else {
                LockView()
            }
        }
        .environmentObject(appLock)
        .task {
            if appState.isConfigured && !appState.showsDemo && appState.requireFaceID {
                await appLock.unlock()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background && appState.requireFaceID {
                appLock.lock()
            }
        }
    }
}

struct LockView: View {
    @EnvironmentObject private var appLock: AppLock

    var body: some View {
        ZStack {
            background

            VStack(spacing: 18) {
                BrandMark(size: 96)

                VStack(spacing: 6) {
                    Text("Camunda Companion")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    Text("Locked for your privacy")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.65))
                }

                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 72, height: 72)
                    Image(systemName: "faceid")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(Brand.amber)
                }
                .padding(.top, 4)

                if let error = appLock.error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(
                            Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .padding(.horizontal, 28)
                }

                Button {
                    Task { await appLock.unlock() }
                } label: {
                    Label("Unlock", systemImage: "lock.open")
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: 280)
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
        }
    }

    private var background: some View {
        ZStack {
            Brand.nightGradient
                .ignoresSafeArea()

            RadialGradient(
                colors: [Brand.orange.opacity(0.35), Color.clear],
                center: .top,
                startRadius: 10,
                endRadius: 340
            )
            .ignoresSafeArea()
        }
    }
}

struct MainTabView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selection: Int = MainTabView.initialSelection()

    var body: some View {
        TabView(selection: $selection) {
            ApprovalsView()
                .tabItem { Label("Approvals", systemImage: "checkmark.shield") }
                .tag(0)
            TasksView()
                .tabItem { Label("Tasks", systemImage: "checklist") }
                .tag(1)
            IncidentsView()
                .tabItem { Label("Incidents", systemImage: "exclamationmark.triangle") }
                .tag(2)
            ConnectionSettingsView(isOnboarding: false)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(3)
        }
        .tint(Brand.orange)
        .onReceive(NotificationCenter.default.publisher(for: .openApprovalsTab)) { _ in
            selection = 0
        }
        .onReceive(NotificationCenter.default.publisher(for: .openIncidentsTab)) { _ in
            selection = 2
        }
        .onChange(of: appState.requestedTab) { _, tab in
            if let tab {
                selection = min(max(tab, 0), 3)
                appState.requestedTab = nil
            }
        }
    }

    /// Tab tags are Approvals 0, Tasks 1, Incidents 2, Settings 3. Screenshot
    /// runs pick a tab through `DEMO_TAB`, and the `-demoTab…` launch arguments
    /// stay supported for automation.
    private static func initialSelection() -> Int {
        if let demo = ProcessInfo.processInfo.environment["DEMO_TAB"] {
            switch demo {
            case "approvals":
                return 0
            case "tasks":
                return 1
            case "incidents":
                return 2
            default:
                break
            }
        }
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-demoTabTasks") { return 1 }
        if arguments.contains("-demoTabIncidents") { return 2 }
        return 0
    }
}
