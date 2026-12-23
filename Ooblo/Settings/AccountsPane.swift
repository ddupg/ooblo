import OobloCore
import SwiftUI

struct AccountsPane: View {
    let settings: AccountSettings
    let preferences: Preferences
    let navigation: SettingsNavigation
    @State private var states: [AccountID: AccountSyncState] = [:]
    @State private var removal: NotificationAccount?
    @State private var confirmsRemoval = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ForEach(settings.providers) { provider in
                SettingsGroup(title: provider.definition.name) {
                    ForEach(settings.accounts.forProvider(provider.id)) { account in
                        accountRow(account)
                        Divider()
                    }
                    if let editor = navigation.editor, editor.providerID == provider.id {
                        TokenForm(settings: settings, provider: provider, navigation: navigation, editor: editor)
                            .id(editor)
                    } else {
                        Button("Add \(provider.definition.name) account…", systemImage: "plus") {
                            navigation.editor = .add(provider.id)
                        }
                    }
                }
            }
            if let problem = settings.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
        }
        .disabled(settings.isWorking)
        .task {
            for await _ in await settings.updates() {
                states = await settings.syncOverview().accounts
            }
        }
        .confirmationDialog(
            "Disconnect account?", isPresented: $confirmsRemoval, titleVisibility: .visible, presenting: removal
        ) { account in
            Button("Disconnect \(settings.accounts.label(for: account))", role: .destructive) {
                Task {
                    if await settings.disconnect(account.id) {
                        if navigation.editor == .reconnect(account.id) { navigation.editor = nil }
                        preferences.readVisibility.showReadByAccount[account.id] = nil
                    }
                }
            }
        } message: { account in
            let name = settings.providers.first { $0.id == account.id.providerID }?.definition.name
            Text(
                "Ooblo will remove the saved token and notifications for this account on \(name ?? account.id.providerID.rawValue)."
            )
        }
    }

    private func accountRow(_ account: NotificationAccount) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "person.crop.circle.fill").font(.title).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(settings.accounts.label(for: account)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(accountStatus(states[account.id])).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reconnect…") { navigation.editor = .reconnect(account.id) }
            Button("Disconnect…", systemImage: "minus.circle", role: .destructive) {
                removal = account
                confirmsRemoval = true
            }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Disconnect account")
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
}

private struct TokenForm: View {
    let settings: AccountSettings
    let provider: TokenProvider
    let navigation: SettingsNavigation
    let editor: SettingsNavigation.Editor
    @State private var token = ""
    @FocusState private var focused: Bool

    private var replacing: AccountID? {
        if case .reconnect(let id) = editor { return id }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let account = settings.accounts.first(where: { $0.id == replacing }) {
                Text("Reconnect \(settings.accounts.label(for: account))").font(.headline)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(provider.fieldLabel).fontWeight(.medium)
                SecureField(provider.fieldLabel, text: $token, prompt: Text("Paste your token"))
                    .labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large)
                    .focused($focused)
                if let help = provider.help {
                    Link(destination: help.url) {
                        HStack(spacing: 4) {
                            Text(help.label)
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                    }.font(.callout)
                }
            }
            Divider()
            HStack {
                Label("Token stored in Keychain", systemImage: "lock").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if settings.isWorking {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Cancel") { navigation.editor = nil }
                    Button(replacing == nil ? "Connect" : "Reconnect") {
                        let submitted = token
                        token = ""
                        Task {
                            let connected = await settings.connect(
                                submitted, providerID: provider.id, replacing: replacing)
                            if connected && navigation.editor == editor { navigation.editor = nil }
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear { focused = true }
    }
}
