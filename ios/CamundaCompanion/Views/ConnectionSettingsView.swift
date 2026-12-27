import SwiftUI

struct ConnectionSettingsView: View {
    let isOnboarding: Bool

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var push = PushService.shared

    @State private var baseURL = ""
    @State private var authMode: AuthMode = .none
    @State private var username = ""
    @State private var secret = ""
    @State private var oidcIssuer = ""
    @State private var oidcClientID = ""
    @State private var oidcScopes = "openid profile"
    @State private var pushRelayURL = ""
    @State private var pushRelayToken = ""
    @State private var pushMessage: String?
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            Form {
                if isOnboarding {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Your cluster, in your pocket")
                                .font(.title3.weight(.semibold))
                            Text("Connect to a Camunda 8 Orchestration Cluster to triage incidents and handle user tasks from your iPhone.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    Section {
                        Button("Explore with demo data") {
                            appState.startDemo()
                        }
                    } footer: {
                        Text("Previews the app with bundled sample tasks and incidents — no cluster needed.")
                    }
                }

                Section("Orchestration cluster") {
                    TextField("Base URL (…/v2)", text: $baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("Authentication", selection: $authMode) {
                        ForEach(AuthMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }

                switch authMode {
                case .none:
                    Section {
                        Text("No credentials are sent. Use this only for local development clusters.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                case .basic:
                    Section("Basic auth") {
                        TextField("Username", text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField("Password", text: $secret)
                    }
                case .bearer:
                    Section("Bearer token") {
                        SecureField("Access token", text: $secret)
                    }
                case .oidc:
                    Section {
                        TextField("Issuer URL", text: $oidcIssuer)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField("Client ID", text: $oidcClientID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Scopes", text: $oidcScopes)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } header: {
                        Text("OIDC")
                    } footer: {
                        Text("Public client using authorization code + PKCE (S256). Redirect URI: camundacompanion://callback")
                    }
                }

                Section {
                    Button("Enable notifications") {
                        Task { await push.requestAuthorizationAndRegister() }
                    }
                    if let token = push.deviceToken, !token.isEmpty {
                        LabeledContent("Device token", value: "\(token.prefix(12))…")
                    }
                    TextField("Relay URL", text: $pushRelayURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("Relay token", text: $pushRelayToken)
                    Button("Register this device with relay") {
                        appState.savePushRelay(url: pushRelayURL, token: pushRelayToken)
                        Task {
                            let result = await push.registerWithRelay(
                                relayURL: appState.config.pushRelayURL,
                                relayToken: appState.relayToken()
                            )
                            pushMessage = result ?? "Registered with relay."
                        }
                    }
                    if let pushMessage {
                        Text(pushMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let error = push.lastError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Push notifications")
                } footer: {
                    Text("Optional. The relay polls your cluster for new incidents and sends APNs alerts. The relay token is stored in the Keychain.")
                }

                Section("Status") {
                    statusRow
                    if authMode == .oidc {
                        if let account = appState.account {
                            LabeledContent("Signed in", value: account.label)
                        }
                        Button(appState.isSignedIn ? "Sign in again" : "Sign in with OIDC") {
                            Task { await appState.signInWithOIDC() }
                        }
                        if appState.isSignedIn {
                            Button("Sign out", role: .destructive) {
                                Task { await appState.signOut() }
                            }
                        }
                        if let authError = appState.authError {
                            Text(authError)
                                .font(.footnote)
                                .foregroundStyle(.red)
                        }
                    }
                    Button("Test connection") {
                        Task { await appState.checkConnection() }
                    }
                }

                Section {
                    Button("Save configuration") { save() }
                        .disabled(baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("Credentials and tokens are stored in the iOS Keychain and only ever leave this device as the Authorization header sent to your cluster.")
                }

                if !isOnboarding {
                    Section {
                        Button("Reset configuration", role: .destructive) {
                            appState.reset()
                        }
                    }
                }
            }
            .navigationTitle(isOnboarding ? "Connect" : "Settings")
            .onAppear(perform: loadIfNeeded)
            .task { await push.refreshStatus() }
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch appState.connectionStatus {
        case .unknown:
            Label("Not checked yet", systemImage: "minus.circle")
                .foregroundStyle(.secondary)
        case .checking:
            Label("Testing connection…", systemImage: "arrow.triangle.2.circlepath")
                .foregroundStyle(.secondary)
        case .connected(let version):
            Label("Connected (\(version))", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
    }

    private func loadIfNeeded() {
        guard !didLoad else { return }
        didLoad = true
        baseURL = appState.config.baseURL
        authMode = appState.config.authMode
        username = appState.config.username
        oidcIssuer = appState.config.oidcIssuer
        oidcClientID = appState.config.oidcClientID
        oidcScopes = appState.config.oidcScopes
        pushRelayURL = appState.config.pushRelayURL
        pushRelayToken = appState.relayToken()
    }

    private func save() {
        var newConfig = appState.config
        newConfig.baseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfig.authMode = authMode
        newConfig.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfig.oidcIssuer = oidcIssuer.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfig.oidcClientID = oidcClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfig.oidcScopes = oidcScopes.trimmingCharacters(in: .whitespacesAndNewlines)
        appState.save(config: newConfig, secret: secret)
        secret = ""
        if newConfig.authMode == .oidc && !appState.isSignedIn {
            Task { await appState.signInWithOIDC() }
        }
    }
}
