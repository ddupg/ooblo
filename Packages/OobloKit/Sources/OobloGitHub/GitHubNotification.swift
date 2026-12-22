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
        let htmlUrl: URL

        var webURL: URL? {
            guard htmlUrl.scheme == "https", htmlUrl.host == "github.com", htmlUrl.port == nil,
                htmlUrl.user == nil, htmlUrl.password == nil, htmlUrl.query == nil, htmlUrl.fragment == nil,
                htmlUrl.pathComponents.count == 3
            else { return nil }
            return htmlUrl
        }

        var descriptor: GroupDescriptor {
            GroupDescriptor(id: String(id), title: fullName, icon: "repo", url: webURL)
        }
    }

    struct Subject: Decodable {
        let title: String
        let type: String
        let url: URL?

        func releaseEndpoint(in repository: Repository) -> URL? {
            guard type == "Release", let url, let repositoryURL = repository.webURL,
                let release = GitHubReleaseLink(endpoint: url), release.matchesRepository(repositoryURL)
            else { return nil }
            return url
        }

        func webURL(in repository: Repository) -> URL? {
            guard let apiURL = url, let repositoryURL = repository.webURL,
                apiURL.scheme == "https", apiURL.host == "api.github.com",
                let number = apiURL.pathComponents.last, GitHubNotification.isNumericID(number)
            else { return nil }
            switch (type, apiURL.pathComponents.dropLast().last) {
            case ("PullRequest", "pulls"):
                return repositoryURL.appending(path: "pull").appending(path: number)
            case ("Issue", "issues"):
                return repositoryURL.appending(path: "issues").appending(path: number)
            default:
                return nil
            }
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
        let webURL = subject.webURL(in: repository)
        let link =
            webURL.map(NotificationLink.direct)
            ?? subject.releaseEndpoint(in: repository).map(NotificationLink.deferred)
        let symbol: String?
        switch subject.type {
        case "PullRequest": symbol = "arrow.triangle.branch"
        case "Issue": symbol = "circle.circle"
        default: symbol = nil
        }
        return InboxNotification(
            id: NotificationID(accountID: accountID, remoteID: id),
            title: subject.title,
            link: link,
            reference: webURL.map { "#" + $0.lastPathComponent },
            symbolName: symbol,
            updatedAt: updatedAt,
            reason: mappedReason,
            isUnread: unread,
            actions: [.markRead],
            groupIDs: [GitHubSession.repositoryGroupingID: String(repository.id)]
        )
    }
}
