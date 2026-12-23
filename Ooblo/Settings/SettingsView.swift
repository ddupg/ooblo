import OobloCore
import SwiftUI

@MainActor @Observable
final class SettingsNavigation {
    enum Page: String, CaseIterable {
        case accounts = "Accounts"
        case inbox = "Inbox"
        case notifications = "Notifications"
        case integrations = "Integrations"

        var symbol: String {
            switch self {
            case .accounts: "person.crop.circle"
            case .inbox: "tray"
            case .notifications: "bell"
            case .integrations: "arrow.triangle.branch"
            }
        }
    }

    enum Editor: Hashable {
        case add(ProviderID)
        case reconnect(AccountID)

        var providerID: ProviderID {
            switch self {
            case .add(let id): id
            case .reconnect(let id): id.providerID
            }
        }
    }

    var page = Page.accounts {
        didSet {
            if page != .accounts { editor = nil }
        }
    }
    var editor: Editor?

    func addAccount(from providers: [TokenProvider]) {
        page = .accounts
        editor = providers.count == 1 ? providers.first.map { .add($0.id) } : nil
    }
}

struct SettingsView: View {
    let settings: AccountSettings
    let notifications: SystemNotifications
    let inboxPreferences: Preferences
    let integrations: IntegrationSettings
    let navigation = SettingsNavigation()

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Color.primary.opacity(0.1).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(navigation.page.rawValue).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    if let problem = inboxPreferences.problem { Text(problem).foregroundStyle(.red) }
                    switch navigation.page {
                    case .accounts:
                        AccountsPane(settings: settings, preferences: inboxPreferences, navigation: navigation)
                    case .inbox:
                        inbox
                    case .notifications:
                        AlertsPane(preferences: inboxPreferences, notifications: notifications)
                    case .integrations:
                        IntegrationsView(model: integrations, accounts: settings.accounts) {
                            navigation.addAccount(from: settings.providers)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
            .id(navigation.page)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 660, idealWidth: 720, minHeight: 408, idealHeight: 464)
        .onChange(of: inboxPreferences.readVisibility) { _, value in
            Task { await settings.setReadVisibility(value) }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ooblo").font(.headline)
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
                        Text(version).font(.caption).foregroundStyle(.secondary)
                            .help(build.map { "Build \($0)" } ?? version)
                    }
                }
            }.padding(16)
            VStack(spacing: 3) {
                ForEach(SettingsNavigation.Page.allCases, id: \.self) { page in
                    let selected = navigation.page == page
                    Button {
                        navigation.page = page
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: page.symbol)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(selected ? Color.white : Color.accentColor)
                                .frame(width: 20)
                            Text(page.rawValue).fontWeight(selected ? .semibold : .regular)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? Color.accentColor : .clear, in: .rect(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 10)
            Spacer()
            Divider().padding(.horizontal, 14)
            Button("Quit Ooblo", systemImage: "power") { NSApp.terminate(nil) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .keyboardShortcut("q").padding(18)
        }
        .frame(width: 178)
        .background(Color.primary.opacity(0.045))
    }

    @ViewBuilder private var inbox: some View {
        @Bindable var preferences = inboxPreferences
        let sources = settings.providers.map(\.definition).filter(\.supportsReadStatus)
        if sources.isEmpty {
            Text("None of your providers support read history.").foregroundStyle(.secondary)
        }
        ForEach(sources) { provider in
            SettingsGroup(title: provider.name) {
                HStack {
                    Text("Default view").fontWeight(.medium)
                    Spacer()
                    Picker(
                        "Default view",
                        selection: Binding(
                            get: { preferences.readVisibility.showReadByProvider[provider.id] ?? false },
                            set: { preferences.readVisibility.showReadByProvider[provider.id] = $0 })
                    ) {
                        Text("Unread only").tag(false)
                        Text("Read and unread").tag(true)
                    }
                    .labelsHidden().pickerStyle(.menu).frame(width: 170)
                }
                ForEach(settings.accounts.forProvider(provider.id)) { account in
                    Divider()
                    let label = settings.accounts.label(for: account)
                    HStack {
                        Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                        Text(label).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Picker(label, selection: $preferences.readVisibility.showReadByAccount[account.id]) {
                            Text("Use default").tag(nil as Bool?)
                            Text("Unread only").tag(Optional(false))
                            Text("Read and unread").tag(Optional(true))
                        }.labelsHidden().frame(width: 170)
                    }
                }
            }
        }
        if !sources.isEmpty {
            Text("Changes take effect on the next sync. The menu bar always shows the unread count.")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 14, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary, lineWidth: 1))
        }
    }
}

private struct AlertsPane: View {
    @Bindable var preferences: Preferences
    let notifications: SystemNotifications
    @State private var permissionMessage: String?

    var body: some View {
        SettingsGroup(title: "On this Mac") {
            Toggle(isOn: $preferences.notificationsEnabled) {
                Text("Show system notifications")
                Text("Get macOS alerts for new inbox activity. Webhooks run independently.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .onChange(of: preferences.notificationsEnabled) { _, enabled in
                permissionMessage = nil
                guard enabled else { return }
                Task {
                    if !(await notifications.requestPermission()), notifications.isEnabled {
                        permissionMessage = "Allow notifications for Ooblo in System Settings."
                    }
                }
            }
            if let permissionMessage { Text(permissionMessage).foregroundStyle(.secondary) }
        }
    }
}
