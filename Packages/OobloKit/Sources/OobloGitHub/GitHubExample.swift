import Foundation
import OobloCore

extension GitHubSession {
    /// The test action never samples an inbox or uses the connected account's identity.
    public static func exampleActivity() -> NotificationActivity {
        let account = NotificationAccount(
            id: AccountID(providerID: definition.id, stableID: "test"), name: "example-user")
        let row = GitHubNotification(
            id: "456", reason: "author", unread: true, updatedAt: .now,
            repository: .init(id: 1, fullName: "example/probe"),
            subject: .init(
                title: "Ooblo test event", type: "PullRequest",
                url: "https://api.github.com/repos/example/probe/pulls/742"))
        return NotificationActivity(
            account: account,
            notification: row.inboxNotification(for: account.id, repositoryURL: row.repository.webURL))
    }
}
