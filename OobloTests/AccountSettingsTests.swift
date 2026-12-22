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
        try check(await restored.disconnect(first.id), "disconnect one provider")
        try check(try await right.token(for: second.id) == "second", "keep other provider token")
        try check(await restarted.snapshot().accounts.map(\.id) == [second.id], "keep other provider account")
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
        let preference = SystemNotifications(preferences: defaults)
        try check(!preference.isEnabled, "system alerts start disabled")
        preference.isEnabled = true
        try check(SystemNotifications(preferences: defaults).isEnabled, "alert preference persists")
        preference.isEnabled = false
        try check(!SystemNotifications(preferences: defaults).isEnabled, "turn alerts off")

        let github = GitHubSession.definition.id
        let work = AccountID(providerID: github, stableID: "shared")
        let personal = AccountID(providerID: github, stableID: "personal")
        let other = AccountID(providerID: ProviderID("mail"), stableID: "shared")
        let inbox = InboxPreferences(preferences: defaults)
        try check(!inbox.readVisibility.showsRead(for: work), "inbox defaults to unread only")
        inbox.readVisibility.showReadByProvider[github] = true
        try check(!inbox.readVisibility.showsRead(for: other), "provider defaults are isolated")
        inbox.readVisibility.showReadByProvider[other.providerID] = true
        inbox.readVisibility.showReadByAccount[work] = false

        let restored = InboxPreferences(preferences: defaults)
        try check(restored.readVisibility.showsRead(for: personal), "provider default persists")
        try check(!restored.readVisibility.showsRead(for: work), "explicit unread-only override persists")
        try check(restored.readVisibility.showsRead(for: other), "same account ID in another provider is isolated")
        restored.readVisibility.showReadByAccount[work] = nil
        let inherited = InboxPreferences(preferences: defaults)
        try check(inherited.readVisibility.showsRead(for: work), "clearing the override restores inheritance")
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
