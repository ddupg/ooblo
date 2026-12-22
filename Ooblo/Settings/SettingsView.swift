import OobloCore
import SwiftUI

struct SettingsView: View {
    let settings: AccountSettings
    let notifications: SystemNotifications
    let inboxPreferences: InboxPreferences
    let providers: [ProviderDefinition]

    @State private var accounts: [AccountID: AccountSyncState] = [:]
    @State private var token = ""
    @State private var editor: CredentialEditor?
    @State private var removal: NotificationAccount?
    @State private var confirmsRemoval = false
    @State private var permissionMessage: String?

    private enum CredentialEditor: Equatable {
        case add
        case reconnect(AccountID)

        var account: AccountID? {
            if case .reconnect(let id) = self { return id }
            return nil
        }
    }

    var body: some View {
        @Bindable var preferences = notifications
        return Form {
            Section("GitHub accounts") {
                ForEach(sortedAccounts) { account in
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
                if let editor {
                    credentialForm(editor)
                } else {
                    Button("Add GitHub account…", systemImage: "plus") { openEditor(.add) }
                }
                if let problem = settings.problem {
                    Text(problem).foregroundStyle(.red)
                }
            }
            .disabled(settings.isWorking)

            ForEach(providers.filter(\.supportsReadStatus)) { provider in
                inboxSection(for: provider)
            }

            Section("Notifications") {
                Toggle("Show system notifications", isOn: $preferences.isEnabled)
                    .onChange(of: preferences.isEnabled) { _, enabled in updateNotifications(enabled) }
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
            "Disconnect GitHub account?",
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

    private func credentialForm(_ editor: CredentialEditor) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            SecureField("Classic personal access token", text: $token)
                .textFieldStyle(.roundedBorder)
            Link(
                "Create a GitHub token with the notifications scope",
                destination: URL(string: "https://github.com/settings/tokens/new?scopes=notifications")!)
            HStack {
                Button("Cancel") {
                    token = ""
                    self.editor = nil
                }
                Button(editor.account == nil ? "Connect" : "Reconnect") {
                    let submitted = token
                    token = ""
                    Task {
                        if await settings.connect(submitted, replacing: editor.account) {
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
