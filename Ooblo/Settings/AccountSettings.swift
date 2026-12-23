import Foundation
import OobloCore

/// A token-based account source registered by the app. Secrets stay in its own credential store.
struct TokenProvider: Identifiable {
    let definition: ProviderDefinition
    let credentials: any CredentialStore
    let fieldLabel: String
    let help: (label: String, url: URL)?
    let authenticate: @MainActor (String) async throws -> any ProviderSession
    let restore: @MainActor (NotificationAccount, String) throws -> any ProviderSession
    var sample: (@Sendable () -> NotificationActivity)?
    let connectionProblem: (any Error) -> String

    var id: ProviderID { definition.id }
}

@Observable @MainActor
final class AccountSettings {
    private let coordinator: NotificationCoordinator
    let providers: [TokenProvider]
    private(set) var accounts: [NotificationAccount] = []
    private(set) var isWorking = false
    private(set) var problem: String?

    init(coordinator: NotificationCoordinator, providers: [TokenProvider]) {
        precondition(Set(providers.map(\.id)).count == providers.count)
        self.coordinator = coordinator
        self.providers = providers
    }

    func restore() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        accounts = []
        for provider in providers {
            do {
                let saved = try await provider.credentials.accounts()
                for account in saved where account.id.providerID == provider.id {
                    guard !Task.isCancelled else { return }
                    accounts.append(account)
                    do {
                        let token = try await provider.credentials.token(for: account.id)
                        let session = try provider.restore(account, token)
                        guard session.account.id == account.id, session.provider.id == provider.id else {
                            throw ProviderSessionError.wrongAccount
                        }
                        await coordinator.register(session)
                    } catch {
                        problem = "Reconnect \(account.name) in \(provider.definition.name)."
                    }
                }
            } catch {
                problem = "Ooblo could not load \(provider.definition.name) accounts from Keychain."
            }
        }
    }

    func connect(_ input: String, providerID: ProviderID, replacing expected: AccountID?) async -> Bool {
        guard !isWorking, let provider = providers.first(where: { $0.id == providerID }) else { return false }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let session = try await provider.authenticate(token)
            try Task.checkCancellation()
            guard session.account.id.providerID == provider.id, session.provider.id == provider.id,
                expected == nil || expected == session.account.id
            else {
                problem = "This token belongs to a different account."
                return false
            }
            try await provider.credentials.save(token, for: session.account)
            accounts.removeAll { $0.id == session.account.id }
            accounts.append(session.account)
            await coordinator.register(session)
            return true
        } catch {
            problem =
                error is CredentialError
                ? "Ooblo could not save these credentials to Keychain." : provider.connectionProblem(error)
            return false
        }
    }

    @discardableResult
    func disconnect(_ account: AccountID) async -> Bool {
        guard !isWorking, let provider = providers.first(where: { $0.id == account.providerID }) else { return false }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do {
            try await provider.credentials.remove(account)
            await coordinator.removeAccount(account)
            accounts.removeAll { $0.id == account }
            return true
        } catch {
            problem = "Ooblo could not remove this account's credentials from Keychain."
            return false
        }
    }

    func setReadVisibility(_ value: InboxReadVisibility) async {
        await coordinator.setReadVisibility(value)
    }

    func updates() async -> AsyncStream<Void> {
        await coordinator.changes()
    }

    func syncOverview() async -> SyncOverview {
        await coordinator.overview()
    }
}

extension Array where Element == NotificationAccount {
    func forProvider(_ provider: ProviderID) -> [NotificationAccount] {
        filter { $0.id.providerID == provider }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Provider headings already distinguish accounts from different services.
    func label(for account: NotificationAccount) -> String {
        let duplicate = contains {
            $0.id.providerID == account.id.providerID && $0.id != account.id && $0.name == account.name
        }
        return duplicate ? "\(account.name) · \(account.id.stableID)" : account.name
    }
}
