import Foundation
import OobloCore
import OobloGitHub

@Observable @MainActor
final class AccountSettings {
    typealias Authenticate = (String) async throws -> any ProviderSession
    typealias Restore = (NotificationAccount, String) throws -> any ProviderSession

    private let coordinator: NotificationCoordinator
    private let credentials: any CredentialStore
    private let authenticate: Authenticate
    private let restoreSession: Restore

    private(set) var accounts: [NotificationAccount] = []
    private(set) var isWorking = false
    private(set) var problem: String?

    init(
        coordinator: NotificationCoordinator,
        credentials: any CredentialStore,
        authenticate: @escaping Authenticate = { try await GitHubSession.authenticate(token: $0) },
        restore: @escaping Restore = { try GitHubSession.restore($0, token: $1) }
    ) {
        self.coordinator = coordinator
        self.credentials = credentials
        self.authenticate = authenticate
        self.restoreSession = restore
    }

    func restore() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            accounts = try await credentials.accounts()
            for account in accounts {
                guard !Task.isCancelled else { return }
                do {
                    let token = try await credentials.token(for: account.id)
                    await coordinator.register(try restoreSession(account, token))
                } catch {
                    problem = "Some saved credentials could not be loaded. Reconnect the affected account."
                }
            }
        } catch {
            problem = "Ooblo could not load its saved accounts from Keychain."
        }
    }

    func connect(_ input: String, replacing expected: AccountID?) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let session = try await authenticate(token)
            try Task.checkCancellation()
            if let expected, expected != session.account.id {
                problem = "This token belongs to a different GitHub account."
                return false
            }
            try await credentials.save(token, for: session.account)
            accounts.removeAll { $0.id == session.account.id }
            accounts.append(session.account)
            await coordinator.register(session)
            return true
        } catch {
            problem = connectionProblem(error)
            return false
        }
    }

    @discardableResult
    func disconnect(_ account: AccountID) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        problem = nil
        defer { isWorking = false }
        do {
            try await credentials.remove(account)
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

    private func connectionProblem(_ error: any Error) -> String {
        switch error {
        case GitHubError.missingNotificationsScope:
            "Use a classic GitHub token with the notifications scope."
        case ProviderSessionError.authenticationRequired:
            "GitHub rejected this token. Check that it is valid and current."
        case ProviderSessionError.rateLimited:
            "GitHub has limited requests. Try again after the rate limit resets."
        case is CredentialError:
            "Ooblo could not save these credentials to Keychain."
        default:
            "Ooblo could not connect to GitHub. Check the connection and try again."
        }
    }
}
