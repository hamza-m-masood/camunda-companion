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

    private static let repositoryURL = URL(string: "https://github.com/hamza-m-masood/camunda-companion")
    private static let privacyPolicyURL = URL(string: "https://github.com/hamza-m-masood/camunda-companion/blob/main/PRIVACY.md")

    var body: some View {
        NavigationStack {
            Form {
                heroSection

                if isOnboarding {
                    highlightsSection
                    demoSection
                }

                clusterSection
                authSections
                pushSection
                statusSection
                saveSection

                if !isOnboarding {
                    privacySection
                    aboutSection
                    resetSection
                }
            }
            .navigationTitle(isOnboarding ? "Connect" : "Settings")
            .navigationBarTitleDisplayMode(isOnboarding ? .inline : .large)
            .scrollDismissesKeyboard(.interactively)
            .onAppear(perform: loadIfNeeded)
            .task { await push.refreshStatus() }
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        Section {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Brand.orange.opacity(0.14))
                        .frame(width: 136, height: 136)
                        .blur(radius: 18)
                    BrandMark(size: 84)
                }

                Text("Camunda Companion")
                    .font(.title2.weight(.bold))

                Text("Your cluster, in your pocket")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.orange)

                Text("Triage incidents and handle user tasks from your iPhone. Connect a Camunda 8 Orchestration Cluster to get started.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    // MARK: - Onboarding highlights + demo

    private var highlightsSection: some View {
        Section {
            highlightRow(
                icon: "exclamationmark.triangle.fill",
                title: "Triage incidents",
                detail: "See what is failing and resolve it in a tap."
            )
            highlightRow(
                icon: "checklist",
                title: "Claim and complete tasks",
                detail: "Pick up user tasks and finish them on the go."
            )
            highlightRow(
                icon: "lock.shield.fill",
                title: "Private by default",
                detail: "Credentials live in the Keychain, gated by Face ID."
            )
        }
    }

    private var demoSection: some View {
        Section {
            Button {
                appState.startDemo()
            } label: {
                Label("Explore with demo data", systemImage: "sparkles")
            }
            .buttonStyle(SecondaryButtonStyle())
        } footer: {
            Text("Previews the app with bundled sample tasks and incidents — no cluster needed.")
        }
    }

    private func highlightRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            GradientIconBadge(systemName: icon, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Cluster

    private var clusterSection: some View {
        Section {
            TextField("Base URL (…/v2)", text: $baseURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Picker("Authentication", selection: $authMode) {
                ForEach(AuthMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
        } header: {
            SectionHeader(title: "Orchestration cluster")
        } footer: {
            Text("The REST API base URL of your cluster, for example https://cluster.example.com/v2.")
        }
    }

    @ViewBuilder
    private var authSections: some View {
        switch authMode {
        case .none:
            Section {
                Text("No credentials are sent. Use this only for local development clusters.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                SectionHeader(title: "Authentication")
            }
        case .basic:
            Section {
                TextField("Username", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("Password", text: $secret)
            } header: {
                SectionHeader(title: "Basic auth")
            }
        case .bearer:
            Section {
                SecureField("Access token", text: $secret)
            } header: {
                SectionHeader(title: "Bearer token")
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
                SectionHeader(title: "OIDC")
            } footer: {
                Text("Public client using authorization code + PKCE (S256). Redirect URI: camundacompanion://callback")
            }
        }
    }

    // MARK: - Push notifications

    private var pushSection: some View {
        Section {
            Button {
                Task { await push.requestAuthorizationAndRegister() }
            } label: {
                Label("Enable notifications", systemImage: "bell.badge")
            }
            if let token = push.deviceToken, !token.isEmpty {
                LabeledContent("Device token", value: "\(token.prefix(12))…")
            }
            TextField("Relay URL", text: $pushRelayURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            SecureField("Relay token", text: $pushRelayToken)
            Button {
                appState.savePushRelay(url: pushRelayURL, token: pushRelayToken)
                Task {
                    let result = await push.registerWithRelay(
                        relayURL: appState.config.pushRelayURL,
                        relayToken: appState.relayToken()
                    )
                    pushMessage = result ?? "Registered with relay."
                }
            } label: {
                Label("Register this device with relay", systemImage: "arrow.up.forward.app")
            }
            if let pushMessage = pushMessage {
                Text(pushMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let error = push.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(StatusTone.red.label)
            }
        } header: {
            SectionHeader(title: "Push notifications")
        } footer: {
            Text("Optional. The relay polls your cluster for new incidents and sends APNs alerts. The relay token is stored in the Keychain.")
        }
    }

    // MARK: - Status

    private var statusSection: some View {
        Section {
            statusRow

            if authMode == .oidc {
                if let account = appState.account {
                    LabeledContent("Signed in", value: account.label)
                }
                Button {
                    Task { await appState.signInWithOIDC() }
                } label: {
                    Label(signInTitle, systemImage: "person.badge.key")
                }
                .buttonStyle(PrimaryButtonStyle())
                if appState.isSignedIn {
                    Button("Sign out", role: .destructive) {
                        Task { await appState.signOut() }
                    }
                }
                if let authError = appState.authError {
                    Text(authError)
                        .font(.footnote)
                        .foregroundStyle(StatusTone.red.label)
                        .multilineTextAlignment(.leading)
                }
            }

            Button {
                Task { await appState.checkConnection() }
            } label: {
                Label("Test connection", systemImage: "antenna.radiowaves.left.and.right")
            }
            .buttonStyle(SecondaryButtonStyle())
        } header: {
            SectionHeader(title: "Status")
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        switch appState.connectionStatus {
        case .unknown:
            HStack(spacing: 8) {
                StatusPill("Not checked yet", tone: .slate)
                Spacer(minLength: 0)
            }
        case .checking:
            HStack(spacing: 10) {
                ProgressView()
                StatusPill("Checking connection", tone: .blue)
                Spacer(minLength: 0)
            }
        case .connected(let version):
            HStack(spacing: 8) {
                StatusPill("Connected · \(version)", tone: .green)
                Spacer(minLength: 0)
            }
        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    StatusPill("Connection failed", tone: .red)
                    Spacer(minLength: 0)
                }
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(StatusTone.red.label)
                    .multilineTextAlignment(.leading)
            }
        }
    }

    // MARK: - Save

    private var saveSection: some View {
        Section {
            Button {
                save()
            } label: {
                Label("Save configuration", systemImage: "checkmark.seal")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } footer: {
            Text("Credentials and tokens are stored in the iOS Keychain and only ever leave this device as the Authorization header sent to your cluster.")
        }
    }

    // MARK: - Settings-only sections

    private var privacySection: some View {
        Section {
            Toggle(
                "Require Face ID",
                isOn: Binding(
                    get: { appState.requireFaceID },
                    set: { appState.requireFaceID = $0 }
                )
            )
        } header: {
            SectionHeader(title: "Privacy")
        } footer: {
            Text("Lock Camunda Companion with Face ID, Touch ID or your passcode when it opens or returns from the background.")
        }
    }

    private var aboutSection: some View {
        Section {
            HStack(spacing: 12) {
                BrandMark(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Camunda Companion")
                        .font(.subheadline.weight(.semibold))
                    Text(versionLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)

            if let url = ConnectionSettingsView.repositoryURL {
                Link(destination: url) {
                    aboutLinkLabel(title: "Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            if let url = ConnectionSettingsView.privacyPolicyURL {
                Link(destination: url) {
                    aboutLinkLabel(title: "Privacy policy", systemImage: "hand.raised")
                }
            }
        } header: {
            SectionHeader(title: "About")
        }
    }

    private var resetSection: some View {
        Section {
            Button("Reset configuration", role: .destructive) {
                appState.reset()
            }
        } footer: {
            Text("Removes the cluster URL, credentials, tokens and relay settings from this device.")
        }
    }

    private func aboutLinkLabel(title: String, systemImage: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Brand.orange)
                .frame(width: 22)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    private var versionLine: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(version) (build \(build))"
    }

    private var signInTitle: String {
        appState.isSignedIn ? "Sign in again" : "Sign in with OIDC"
    }

    // MARK: - Loading / saving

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
