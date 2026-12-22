import OobloCore
import SwiftUI

struct SettingsView: View {
    let settings: AccountSettings
    let notifications: SystemNotifications
    let inboxPreferences: Preferences
    let integrations: IntegrationSettings

    @State private var accounts: [AccountID: AccountSyncState] = [:]
    @State private var token = ""
    @State private var editor: CredentialEditor?
    @State private var removal: NotificationAccount?
    @State private var confirmsRemoval = false
    @State private var permissionMessage: String?

    private enum CredentialEditor: Equatable {
        case add(ProviderID)
        case reconnect(AccountID)

        var providerID: ProviderID {
            switch self {
            case .add(let id): id
            case .reconnect(let account): account.providerID
            }
        }

        var account: AccountID? {
            if case .reconnect(let id) = self { return id }
            return nil
        }
    }

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            IntegrationsView(model: integrations, accounts: settings.accounts)
                .tabItem { Label("Integrations", systemImage: "arrow.triangle.branch") }
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 440, idealHeight: 500)
    }

    private var general: some View {
        @Bindable var preferences = inboxPreferences
        return Form {
            ForEach(settings.providers) { provider in accountSection(provider) }
            if let problem = settings.problem { Text(problem).foregroundStyle(.red) }

            ForEach(settings.providers.map(\.definition).filter(\.supportsReadStatus)) { provider in
                inboxSection(for: provider)
            }

            if let problem = preferences.problem { Text(problem).foregroundStyle(.red) }
            Section("Notifications") {
                Toggle("Show system notifications", isOn: $preferences.notificationsEnabled)
                    .onChange(of: preferences.notificationsEnabled) { _, enabled in updateNotifications(enabled) }
                if let permissionMessage {
                    Text(permissionMessage).foregroundStyle(.secondary)
                }
            }

            Button("Quit Ooblo") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .formStyle(.grouped)
        .onChange(of: inboxPreferences.readVisibility) { _, value in
            Task { await settings.setReadVisibility(value) }
        }
        .frame(minWidth: 490, minHeight: 350)
        .task {
            for await _ in await settings.updates() {
                accounts = await settings.syncOverview().accounts
            }
        }
        .confirmationDialog(
            "Disconnect account?",
            isPresented: $confirmsRemoval,
            titleVisibility: .visible,
            presenting: removal
        ) { account in
            Button("Disconnect \(account.name)", role: .destructive) {
                Task {
                    if await settings.disconnect(account.id) {
                        inboxPreferences.readVisibility.showReadByAccount[account.id] = nil
                    }
                }
            }
        } message: { account in
            Text("Ooblo will remove the saved token and notifications for \(account.name).")
        }
    }

    private func accountSection(_ provider: TokenProvider) -> some View {
        Section("\(provider.definition.name) accounts") {
            ForEach(sortedAccounts.filter { $0.id.providerID == provider.id }) { account in
                HStack {
                    VStack(alignment: .leading) {
                        Text(account.name).fontWeight(.medium)
                        Text(accountStatus(accounts[account.id]))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Reconnect…") { openEditor(.reconnect(account.id)) }
                    Button("Disconnect…", role: .destructive) {
                        removal = account
                        confirmsRemoval = true
                    }
                }
            }
            if let editor, editor.providerID == provider.id {
                credentialForm(editor, provider: provider)
            } else {
                Button("Add \(provider.definition.name) account…", systemImage: "plus") {
                    openEditor(.add(provider.id))
                }
            }
        }
        .disabled(settings.isWorking)
    }

    private var sortedAccounts: [NotificationAccount] {
        settings.accounts.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func inboxSection(for provider: ProviderDefinition) -> some View {
        Section("\(provider.name) inbox") {
            Picker(
                "Default",
                selection: Binding(
                    get: { inboxPreferences.readVisibility.showReadByProvider[provider.id] ?? false },
                    set: { inboxPreferences.readVisibility.showReadByProvider[provider.id] = $0 })
            ) {
                Text("Unread only").tag(false)
                Text("Read and unread").tag(true)
            }
            Text("Changes to read history take effect at the next allowed sync.")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(sortedAccounts.filter { $0.id.providerID == provider.id }) { account in
                Picker(
                    account.name,
                    selection: Binding(
                        get: { inboxPreferences.readVisibility.showReadByAccount[account.id] },
                        set: { inboxPreferences.readVisibility.showReadByAccount[account.id] = $0 })
                ) {
                    Text("Follow provider default").tag(nil as Bool?)
                    Text("Unread only").tag(Optional(false))
                    Text("Read and unread").tag(Optional(true))
                }
            }
        }
    }

    private func openEditor(_ editor: CredentialEditor) {
        token = ""
        self.editor = editor
    }

    private func credentialForm(_ editor: CredentialEditor, provider: TokenProvider) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SecureField(provider.fieldLabel, text: $token)
                .textFieldStyle(.roundedBorder)
            if let help = provider.help { Link(help.label, destination: help.url) }
            HStack {
                Button("Cancel") {
                    token = ""
                    self.editor = nil
                }
                Button(editor.account == nil ? "Connect" : "Reconnect") {
                    let submitted = token
                    token = ""
                    Task {
                        if await settings.connect(submitted, providerID: provider.id, replacing: editor.account) {
                            self.editor = nil
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func accountStatus(_ status: AccountSyncState?) -> String {
        switch status {
        case .waiting: "Waiting to sync"
        case .syncing: "Syncing…"
        case .current: "Connected"
        case .retrying: "Sync will retry"
        case .authenticationRequired, nil: "Reconnect required"
        }
    }

    private func updateNotifications(_ enabled: Bool) {
        permissionMessage = nil
        guard enabled else { return }
        Task {
            if !(await notifications.requestPermission()), notifications.isEnabled {
                permissionMessage = "Allow notifications for Ooblo in System Settings."
            }
        }
    }
}
