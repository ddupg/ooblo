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
    }

    static func isNumericID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    func inboxNotification(for accountID: AccountID, repositoryURL: URL?) -> InboxNotification {
        let mappedReason: NotificationReason
        switch reason {
        case "mention", "team_mention": mappedReason = .mention
        case "review_requested": mappedReason = .reviewRequested
        default: mappedReason = .other(reason)
        }
        let kind = GitHubSubjectKind(rawValue: subject.type)
        let target = kind?.target(for: subject.url)
        let destination = repositoryURL.flatMap { target?.destination(in: $0) }
        let objectID = destination == nil ? nil : target?.objectID
        let metadata = GitHubActivityMetadata(
            repository: repository.fullName, subjectType: subject.type, reason: reason, reference: objectID,
            destination: destination, authorEndpoint: destination == nil ? nil : target?.authorEndpoint)
        return InboxNotification(
            id: NotificationID(accountID: accountID, remoteID: id),
            title: subject.title,
            link: destination ?? .inbox(GitHubNotificationLink.inbox(for: repositoryURL)),
            reference: objectID.map { "#" + $0 },
            activityMetadata: metadata,
            icon: kind?.icon,
            updatedAt: updatedAt,
            reason: mappedReason,
            isUnread: unread,
            actions: [.markRead],
            groupIDs: [GitHubSession.repositoryGroupingID: String(repository.id)]
        )
    }
}

struct GitHubActivityMetadata: ActivityMetadata {
    let repository: String
    let subjectType: String
    let reason: String
    let reference: String?
    let destination: NotificationLink?
    let authorEndpoint: URL?

    var subject: String? {
        guard case .direct(let url) = destination else { return nil }
        return url.pathComponents.dropFirst().joined(separator: "/")
    }

    var attributes: [String: String] {
        var fields = ["repository": repository, "subject_type": subjectType, "reason": reason]
        fields["reference"] = reference
        return fields
    }

    static func inboxDetails(for item: InboxNotification) -> [InboxDetail] {
        let metadata = item.activityMetadata as? Self
        let reason: String? =
            switch item.reason {
            case .mention: "Mentioned you"
            case .reviewRequested: "Review requested"
            case .other("subscribed"): nil
            case .other(let label): label.replacingOccurrences(of: "_", with: " ").capitalized
            }
        return [
            item.reference.map(InboxDetail.text),
            metadata?.authorEndpoint.map { .deferred($0.absoluteString) },
            reason.map(InboxDetail.text),
        ].compactMap { $0 }
    }
}

enum GitHubSubjectKind: String, CaseIterable {
    case issue = "Issue"
    case pullRequest = "PullRequest"
    case discussion = "Discussion"
    case commit = "Commit"
    case workflowRun = "WorkflowRun"
    case release = "Release"

    var icon: NotificationIcon {
        switch self {
        case .issue: NotificationIcon(.asset("issue-opened", bundle: .module), label: "Issue")
        case .pullRequest: NotificationIcon(.asset("git-pull-request", bundle: .module), label: "Pull request")
        case .discussion: NotificationIcon(.asset("comment-discussion", bundle: .module), label: "Discussion")
        case .commit: NotificationIcon(.asset("git-commit", bundle: .module), label: "Commit")
        case .workflowRun: NotificationIcon(.asset("workflow", bundle: .module), label: "Workflow run")
        case .release: NotificationIcon(.asset("tag", bundle: .module), label: "Release")
        }
    }
}
