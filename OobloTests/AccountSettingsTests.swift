import AppKit
import Foundation
import OobloCore
import OobloGitHub

private enum SettingsTestError: Error {
    case checkFailed(String)
}

@MainActor
private final class SettingsMenuTarget: NSObject {
    @objc func showSettings(_ sender: Any?) {}
}

private actor MemoryCredentials: CredentialStore {
    private var entries: [AccountID: (NotificationAccount, String)] = [:]

    func accounts() -> [NotificationAccount] { entries.values.map(\.0) }
    func token(for account: AccountID) throws -> String {
        guard let token = entries[account]?.1 else { throw CredentialError.invalidItem }
        return token
    }
    func save(_ token: String, for account: NotificationAccount) { entries[account.id] = (account, token) }
    func remove(_ account: AccountID) { entries.removeValue(forKey: account) }
}

private struct FixtureSession: ProviderSession {
    let account: NotificationAccount
    var provider = GitHubSession.definition

    func sync(validator: String?) throws -> NotificationSyncResult {
        let item = InboxNotification(
            id: NotificationID(accountID: account.id, remoteID: "shared"), title: "Shared pull request",
            updatedAt: .now,
            reason: .mention, isUnread: true, actions: [.markRead])
        let snapshot = try NotificationSnapshot(accountID: account.id, notifications: [item])
        return NotificationSyncResult(update: .snapshot(snapshot))
    }

    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) -> NotificationActionResults {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, .success(())) })
    }
}

@main
enum AccountSettingsTests {
    @MainActor static func main() async throws {
        let keychain = CommandLine.arguments.contains("--keychain")
        let credentials: any CredentialStore =
            keychain
            ? KeychainCredentials(
                service: "io.github.ddupg.Ooblo.test.\(UUID().uuidString)",
                providerID: GitHubSession.definition.id)
            : MemoryCredentials()
        let work = NotificationAccount(
            id: AccountID(providerID: GitHubSession.definition.id, stableID: "101"), name: "Work")
        let personal = NotificationAccount(
            id: AccountID(providerID: GitHubSession.definition.id, stableID: "102"), name: "Personal")
        do {
            try await checkAccounts(credentials, work: work, personal: personal)
        } catch {
            try? await credentials.remove(work.id)
            try? await credentials.remove(personal.id)
            throw error
        }
        try await checkProviders()
        try checkAccountNavigation()
        try checkPreferences()
        try checkApplicationShortcuts()
        print(
            keychain ? "Account settings and isolated macOS Keychain passed" : "Account settings and preferences passed"
        )
    }

    @MainActor
    private static func checkAccounts(
        _ credentials: any CredentialStore, work: NotificationAccount, personal: NotificationAccount
    ) async throws {
        let authenticate: @MainActor (String) async throws -> any ProviderSession = { token in
            switch token {
            case "work-token", "updated-work-token": FixtureSession(account: work)
            case "personal-token": FixtureSession(account: personal)
            default: throw ProviderSessionError.authenticationRequired
            }
        }
        let coordinator = NotificationCoordinator()
        let settings = AccountSettings(
            coordinator: coordinator, providers: [source(credentials, authenticate: authenticate)])
        await settings.restore()
        try check(settings.accounts.isEmpty, "fresh install has no accounts")
        try check(await settings.connect("work-token", providerID: work.id.providerID, replacing: nil), "connect work")
        try check(
            await settings.connect("personal-token", providerID: work.id.providerID, replacing: nil), "connect personal"
        )
        try await checkReadOnOpen(coordinator, work: work.id, personal: personal.id)
        try check(
            await settings.connect("updated-work-token", providerID: work.id.providerID, replacing: work.id),
            "update work")
        try check(
            !(await settings.connect("personal-token", providerID: work.id.providerID, replacing: work.id)),
            "reject mismatched replacement")
        try check(settings.accounts.count == 2, "do not duplicate an account")
        try check(try await credentials.token(for: work.id) == "updated-work-token", "upsert an exact account")
        try check(try await credentials.token(for: personal.id) == "personal-token", "keep the other token")

        try await checkRestore(credentials, work: work, personal: personal)
    }

    @MainActor
    private static func source(
        _ credentials: any CredentialStore,
        definition: ProviderDefinition = GitHubSession.definition,
        authenticate: @escaping @MainActor (String) async throws -> any ProviderSession = { _ in
            throw ProviderSessionError.authenticationRequired
        }
    ) -> TokenProvider {
        TokenProvider(
            definition: definition, credentials: credentials, fieldLabel: "Token", help: nil,
            authenticate: authenticate,
            restore: { account, _ in FixtureSession(account: account, provider: definition) },
            connectionProblem: { _ in "Connection failed" })
    }

    @MainActor
    private static func checkProviders() async throws {
        let github = GitHubSession.definition
        let other = ProviderDefinition(id: ProviderID("other"), name: "Other")
        let first = NotificationAccount(id: AccountID(providerID: github.id, stableID: "1"), name: "Shared")
        let second = NotificationAccount(id: AccountID(providerID: other.id, stableID: "1"), name: "Shared")
        let left = MemoryCredentials()
        let right = MemoryCredentials()
        let sources = [
            source(left) { _ in FixtureSession(account: first) },
            source(right, definition: other) { _ in FixtureSession(account: second, provider: other) },
        ]
        let settings = AccountSettings(coordinator: NotificationCoordinator(initiallyOnline: false), providers: sources)
        try check(await settings.connect("first", providerID: github.id, replacing: nil), "first provider")
        try check(await settings.connect("second", providerID: other.id, replacing: nil), "second provider")
        let restarted = NotificationCoordinator(initiallyOnline: false)
        let restored = AccountSettings(coordinator: restarted, providers: sources)
        await restored.restore()
        try check(await restarted.snapshot().accounts.count == 2, "restore both providers")
        try check(
            restored.accounts.forProvider(github.id).map(\.id) == [first.id], "only show this provider's accounts")
        try check(restored.accounts.label(for: first) == first.name, "provider headings distinguish matching names")
        let third = NotificationAccount(id: AccountID(providerID: github.id, stableID: "2"), name: first.name)
        let names = restored.accounts + [third]
        try check(
            names.label(for: first) != names.label(for: third), "same-provider duplicates include their stable ID")
        try check(await restored.disconnect(first.id), "disconnect one provider")
        try check(try await right.token(for: second.id) == "second", "keep other provider token")
        try check(await restarted.snapshot().accounts.map(\.id) == [second.id], "keep other provider account")
    }

    @MainActor
    private static func checkAccountNavigation() throws {
        let provider = source(MemoryCredentials())
        let other = source(MemoryCredentials(), definition: ProviderDefinition(id: ProviderID("other"), name: "Other"))
        let navigation = SettingsNavigation()
        navigation.page = .integrations
        navigation.addAccount(from: [provider])
        try check(navigation.page == .accounts, "connect routes an open window to Accounts")
        try check(navigation.editor == .add(provider.id), "show the only provider's token field directly")
        navigation.editor = .reconnect(AccountID(providerID: provider.id, stableID: "1"))
        navigation.page = .inbox
        try check(navigation.editor == nil, "leaving Accounts clears the credential editor")
        navigation.addAccount(from: [provider, other])
        try check(navigation.page == .accounts && navigation.editor == nil, "let the user choose a provider")
    }

    @MainActor
    private static func checkRestore(
        _ credentials: any CredentialStore, work: NotificationAccount, personal: NotificationAccount
    ) async throws {
        let restarted = NotificationCoordinator(initiallyOnline: false)
        let restored = AccountSettings(coordinator: restarted, providers: [source(credentials)])
        await restored.restore()
        try check(await restarted.snapshot().accounts.count == 2, "restore both accounts offline")
        await restarted.setOnline(true)
        let deadline = ContinuousClock.now + .seconds(3)
        while await restarted.overview().unread.total != 2 {
            try check(ContinuousClock.now < deadline, "load both isolated snapshots")
            try await Task.sleep(for: .milliseconds(1))
        }
        await restored.disconnect(work.id)
        try check(await restarted.overview().unread.total == 1, "disconnect clears only its unread notifications")
        try check(try await credentials.accounts().map(\.id) == [personal.id], "disconnect deletes only its token")
        await restored.disconnect(personal.id)
        try check(await restarted.snapshot().accounts.isEmpty, "last account clears the inbox")
        try check(try await credentials.accounts().isEmpty, "no credentials remain")
    }

    @MainActor
    private static func checkPreferences() throws {
        let suite = "io.github.ddupg.Ooblo.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: home) }
        let file = ConfigurationFile(
            url: ConfigurationFile.location(home: home, environment: ["XDG_CONFIG_HOME": "relative"]))
        try check(file.url.path == home.path + "/.config/ooblo/config.json", "relative paths are ignored")
        let xdg = ConfigurationFile.location(environment: ["XDG_CONFIG_HOME": home.path])
        try check(xdg.path == home.path + "/ooblo/config.json", "absolute XDG path")
        let inbox = Preferences(file: file, defaults: defaults)
        let alerts = SystemNotifications(preferences: inbox)
        try check(!alerts.isEnabled && !FileManager.default.fileExists(atPath: file.url.path), "lazy defaults")
        inbox.notificationsEnabled = true
        try check(alerts.isEnabled && (try file.load(migrating: defaults)).notificationsEnabled, "live alerts persist")
        inbox.notificationsEnabled = false
        try check(!alerts.isEnabled, "turn alerts off")

        let github = GitHubSession.definition.id
        let work = AccountID(providerID: github, stableID: "shared")
        let personal = AccountID(providerID: github, stableID: "personal")
        let other = AccountID(providerID: ProviderID("mail"), stableID: "shared")
        try check(!inbox.readVisibility.showsRead(for: work), "inbox defaults to unread only")
        inbox.readVisibility.showReadByProvider[github] = true
        try check(!inbox.readVisibility.showsRead(for: other), "provider defaults are isolated")
        inbox.readVisibility.showReadByProvider[other.providerID] = true
        inbox.readVisibility.showReadByAccount[work] = false

        let restored = Preferences(file: file, defaults: defaults)
        try check(restored.readVisibility.showsRead(for: personal), "provider default persists")
        try check(!restored.readVisibility.showsRead(for: work), "explicit unread-only override persists")
        try check(restored.readVisibility.showsRead(for: other), "same account ID in another provider is isolated")
        restored.readVisibility.showReadByAccount[work] = nil
        let inherited = Preferences(file: file, defaults: defaults)
        try check(inherited.readVisibility.showsRead(for: work), "clearing the override restores inheritance")
        try migrate(file, defaults, inbox.value)
    }

    @MainActor
    private static func migrate(_ file: ConfigurationFile, _ defaults: UserDefaults, _ original: Configuration) throws {
        let key = "InboxReadVisibility"
        let enabled = "SystemNotificationsEnabled"
        defaults.set(try JSONEncoder().encode(original.readVisibility), forKey: key)
        try FileManager.default.removeItem(at: file.url)
        defaults.set("bad", forKey: enabled)
        let invalidLegacy = Preferences(file: file, defaults: defaults)
        try check(invalidLegacy.problem != nil && defaults.data(forKey: key) != nil, "retain invalid legacy settings")
        defaults.set(false, forKey: enabled)
        let migrated = Preferences(file: file, defaults: defaults)
        try check(migrated.value == original && migrated.problem == nil, "import existing overrides and explicit false")
        try check(
            defaults.object(forKey: key) == nil && defaults.object(forKey: enabled) == nil, "retire migrated keys")
        defaults.set(true, forKey: enabled)
        try check(try file.load(migrating: defaults) == original, "existing file wins")
        for invalid in ["{", #"{"version":2}"#, #"{"version":1,"providers":false}"#] {
            let bytes = Data(invalid.utf8)
            try bytes.write(to: file.url)
            let broken = Preferences(file: file, defaults: defaults)
            broken.notificationsEnabled = true
            try check(broken.problem != nil && (try Data(contentsOf: file.url)) == bytes, "preserve invalid files")
        }
        let blocked = ConfigurationFile(url: file.url.appendingPathComponent("config.json"))
        let failed = Preferences(file: blocked, defaults: defaults)
        try check(failed.problem != nil && defaults.bool(forKey: enabled), "retain source on failure")
        let active = Preferences(
            file: ConfigurationFile(url: file.url.deletingLastPathComponent().appendingPathComponent("new.json")),
            defaults: defaults)
        try check(active.notificationsEnabled, "migrate true")
        try FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
        try Data().write(to: file.url.deletingLastPathComponent())
        active.notificationsEnabled = false
        try check(active.problem != nil && active.notificationsEnabled, "publish only after a successful save")
    }

    @MainActor
    private static func checkApplicationShortcuts() throws {
        let target = SettingsMenuTarget()
        let showSettings = #selector(SettingsMenuTarget.showSettings(_:))
        let menu = ApplicationMenu.make(settingsTarget: target, settingsAction: showSettings)
        let application = menu.items.first { $0.submenu?.title == "Ooblo" }?.submenu
        let settings = application?.items.first { $0.keyEquivalent == "," }
        try check(
            settings?.action == showSettings && settings?.target === target
                && settings?.keyEquivalentModifierMask == .command,
            "Command-comma should open settings")

        let file = menu.items.first { $0.submenu?.title == "File" }?.submenu
        let close = file?.items.first { $0.keyEquivalent == "w" }
        try check(
            close?.action == #selector(NSWindow.performClose(_:)) && close?.target == nil
                && close?.keyEquivalentModifierMask == .command,
            "Command-w should close the focused window")

        let edit = menu.items.first { $0.submenu?.title == "Edit" }?.submenu
        let actions: [(String, Selector)] = [
            ("z", NSSelectorFromString("undo:")),
            ("x", #selector(NSText.cut(_:))), ("c", #selector(NSText.copy(_:))),
            ("v", #selector(NSText.paste(_:))), ("a", #selector(NSResponder.selectAll(_:))),
        ]
        for (key, selector) in actions {
            let command = edit?.items.first { $0.keyEquivalent == key && $0.keyEquivalentModifierMask == .command }
            try check(
                command?.action == selector && command?.target == nil,
                "The Edit menu should send \(selector) to the first responder")
        }
        let redo = edit?.items.first { $0.keyEquivalent == "z" && $0.keyEquivalentModifierMask == [.command, .shift] }
        try check(
            redo?.action == NSSelectorFromString("redo:") && redo?.target == nil,
            "Shift-Command-z should send redo: to the first responder")
    }

    private static func check(_ expression: Bool, _ context: String) throws {
        guard expression else { throw SettingsTestError.checkFailed(context) }
    }
}

extension AccountSettingsTests {
    @MainActor
    private static func checkReadOnOpen(
        _ coordinator: NotificationCoordinator, work: AccountID, personal: AccountID
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while await coordinator.overview().unread.total != 2 {
            try check(ContinuousClock.now < deadline, "load both accounts before opening a notification")
            try await Task.sleep(for: .milliseconds(1))
        }
        let workID = NotificationID(accountID: work, remoteID: "shared")
        let personalID = NotificationID(accountID: personal, remoteID: "shared")
        let store = await coordinator.snapshot()
        guard let target = store.readTarget(for: workID), let other = store.readTarget(for: personalID) else {
            throw SettingsTestError.checkFailed("both accounts should have a readable notification")
        }
        let accepted = InboxReadState.openCompletion(for: target, using: coordinator.markRead)
        let rejected = InboxReadState.openCompletion(for: other, using: coordinator.markRead)
        await Task.detached { @Sendable in
            dispatchPrecondition(condition: .notOnQueue(.main))
            rejected(false)
            accepted(true)
        }.value
        while await coordinator.snapshot().notification(workID)?.isUnread == true {
            try check(ContinuousClock.now < deadline, "an accepted link marks its notification as read")
            try await Task.sleep(for: .milliseconds(1))
        }
        let updated = await coordinator.snapshot()
        try check(updated.notification(workID)?.isUnread == false, "read the accepted notification")
        try check(updated.notification(personalID)?.isUnread == true, "leave the rejected notification unread")
    }
}
