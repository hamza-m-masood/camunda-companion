import SwiftUI

struct RootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        if appState.isConfigured {
            MainTabView()
        } else {
            ConnectionSettingsView(isOnboarding: true)
        }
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
