import Foundation
import OobloCore

@testable import OobloGitHub

/// Both accounts see the same two threads. Each thread changes once, after the baseline.
actor IntegrationFixture: ProviderSession {
    let account: NotificationAccount
    let provider = GitHubSession.definition
    private(set) var syncs = 0

    init(_ id: String) {
        account = NotificationAccount(id: AccountID(providerID: GitHubSession.definition.id, stableID: id), name: id)
    }

    func sync(validator: String?) throws -> NotificationSyncResult {
        syncs += 1
        if syncs > 2 { return NotificationSyncResult(update: .unchanged, pollInterval: .seconds(60)) }
        let rows = ["PullRequest", "Issue"].enumerated().map { index, type in
            let path = index == 0 ? "pulls" : "issues"
            let row = GitHubNotification(
                id: String(456 + index), reason: "mention", unread: true,
                updatedAt: Date(timeIntervalSince1970: Double(1_797_926_400 + syncs)),
                repository: .init(id: 1, fullName: "example/probe"),
                subject: .init(
                    title: "Example \(type)", type: type,
                    url: "https://api.github.com/repos/example/probe/\(path)/\(742 + index)"))
            return row.inboxNotification(for: account.id, repositoryURL: row.repository.webURL)
        }
        let snapshot = try NotificationSnapshot(accountID: account.id, notifications: rows)
        return NotificationSyncResult(update: .snapshot(snapshot), pollInterval: .milliseconds(100))
    }

    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) -> NotificationActionResults {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, .success(())) })
    }

    nonisolated var rule: IntegrationRule {
        IntegrationRule(
            name: "Open source reviews", account: account.id,
            filters: [
                IntegrationFilter(field: "repository", operation: "starts_with", values: ["example/"]),
                IntegrationFilter(field: "subject_type", operation: "in", values: ["PullRequest"]),
            ], destination: IntegrationDestination(endpoint: "test-hook"))
    }
}
