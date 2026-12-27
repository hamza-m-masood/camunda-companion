import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var appLock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !appState.isConfigured {
                ConnectionSettingsView(isOnboarding: true)
            } else if appState.isDemo || appLock.isUnlocked {
                MainTabView()
            } else {
                LockView()
            }
        }
        .environmentObject(appLock)
        .task {
            if appState.isConfigured && !appState.isDemo {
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
    var body: some View {
        TabView {
            TasksView()
                .tabItem { Label("Tasks", systemImage: "checklist") }
            IncidentsView()
                .tabItem { Label("Incidents", systemImage: "exclamationmark.triangle") }
            ConnectionSettingsView(isOnboarding: false)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}
