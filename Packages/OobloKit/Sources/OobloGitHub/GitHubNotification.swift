import Foundation
import OobloCore

struct GitHubNotification: Decodable {
    let id: String
    let reason: String
    let unread: Bool
    let updatedAt: Date
    let repository: Repository
    let subject: Subject

    struct Repository: Decodable {
        let id: Int64
        let fullName: String

        var webURL: URL? {
            GitHubNotificationLink.repositoryWebURL(fullName: fullName)
        }

        var descriptor: GroupDescriptor {
            GroupDescriptor(id: String(id), title: fullName, icon: "repo", url: webURL)
        }
    }

    struct Subject: Decodable {
        let title: String
        let type: String
        let url: String?

        var target: GitHubNotificationLink? {
            guard let url, let endpoint = URL(string: url), let kind = GitHubNotificationLink.Kind(rawValue: type)
            else { return nil }
            return GitHubNotificationLink(endpoint: endpoint, kind: kind)
        }
    }

    static func isNumericID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    func inboxNotification(for accountID: AccountID) -> InboxNotification {
        let mappedReason: NotificationReason
        switch reason {
        case "mention", "team_mention": mappedReason = .mention
        case "review_requested": mappedReason = .reviewRequested
        default: mappedReason = .other(reason)
        }
        let repositoryURL = repository.webURL
        let target = subject.target
        let destination = repositoryURL.flatMap { target?.destination(in: $0) }
        let symbol: String?
        switch subject.type {
        case "PullRequest": symbol = "arrow.triangle.branch"
        case "Issue": symbol = "circle.circle"
        case "Discussion": symbol = "bubble.left.and.bubble.right"
        default: symbol = nil
        }
        return InboxNotification(
            id: NotificationID(accountID: accountID, remoteID: id),
            title: subject.title,
            link: destination ?? .inbox(GitHubNotificationLink.inbox(for: repositoryURL)),
            reference: destination == nil ? nil : target?.reference,
            symbolName: symbol,
            updatedAt: updatedAt,
            reason: mappedReason,
            isUnread: unread,
            actions: [.markRead],
            groupIDs: [GitHubSession.repositoryGroupingID: String(repository.id)]
        )
    }
}
