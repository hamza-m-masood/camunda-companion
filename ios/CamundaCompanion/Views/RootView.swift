import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var appLock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !appState.isConfigured {
                ConnectionSettingsView(isOnboarding: true)
            } else if appState.showsDemo || appLock.isUnlocked {
                MainTabView()
            } else {
                LockView()
            }
        }
        .environmentObject(appLock)
        .task {
            if appState.isConfigured && !appState.showsDemo {
                await appLock.unlock()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                appLock.lock()
            }
        }
    }
}

struct LockView: View {
    @EnvironmentObject private var appLock: AppLock

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Camunda Companion is locked")
                .font(.headline)
            if let error = appLock.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            Button("Unlock") {
                Task { await appLock.unlock() }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}

struct MainTabView: View {
    @State private var selection: Int = MainTabView.initialSelection()

    var body: some View {
        TabView(selection: $selection) {
            TasksView()
                .tabItem { Label("Tasks", systemImage: "checklist") }
                .tag(0)
            IncidentsView()
                .tabItem { Label("Incidents", systemImage: "exclamationmark.triangle") }
                .tag(1)
            ConnectionSettingsView(isOnboarding: false)
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(2)
        }
    }

    private static func initialSelection() -> Int {
        if ProcessInfo.processInfo.environment["DEMO_TAB"] == "incidents" {
            return 1
        }
        return ProcessInfo.processInfo.arguments.contains("-demoTabIncidents") ? 1 : 0
    }
}
