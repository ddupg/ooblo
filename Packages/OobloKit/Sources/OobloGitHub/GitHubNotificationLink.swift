import Foundation
import OobloCore

struct GitHubNotificationLink {
    private static let webOrigin = URL(string: "https://github.com")!

    private let endpoint: URL
    private let kind: GitHubSubjectKind
    private let repository: [String]
    private let identifier: String

    init?(endpoint: URL, kind: GitHubSubjectKind) {
        let path = endpoint.pathComponents
        guard Self.isHTTPS(endpoint, host: "api.github.com"), path.count >= 6, path[1] == "repos",
            path.dropFirst(4).dropLast().joined(separator: "/") == kind.paths.api,
            let identifier = path.last, kind.accepts(identifier)
        else { return nil }
        let repository = Array(path[2...3])
        guard Self.isRepository(repository) else { return nil }
        self.endpoint = endpoint
        self.kind = kind
        self.repository = repository.map { $0.lowercased() }
        self.identifier = identifier
    }

    var objectID: String? {
        switch kind {
        case .issue, .pullRequest, .discussion: identifier
        default: nil
        }
    }

    var authorEndpoint: URL? {
        switch kind {
        case .issue, .pullRequest: endpoint
        default: nil
        }
    }

    func destination(in repositoryURL: URL) -> NotificationLink? {
        guard matchesRepository(repositoryURL) else { return nil }
        guard let path = kind.paths.web else { return .deferred(endpoint) }
        return .direct(repositoryURL.appending(path: path).appending(path: identifier))
    }

    func releaseWebURL(from data: Data) throws -> URL {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let url = try decoder.decode(ReleaseResponse.self, from: data).htmlUrl
        let path = url.pathComponents
        guard kind == .release, Self.isHTTPS(url, host: "github.com"), path.count >= 6,
            matchesRepository(url), path[3] == "releases", path[4] == "tag"
        else { throw GitHubError.invalidResponse }
        return url
    }

    static func repositoryWebURL(fullName: String) -> URL? {
        let path = fullName.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard isRepository(path) else { return nil }
        return webOrigin.appending(path: fullName)
    }

    static func inbox(for repositoryURL: URL?) -> URL {
        let inbox = webOrigin.appending(path: "notifications")
        guard let repositoryURL else { return inbox }
        let repository = repositoryURL.pathComponents.dropFirst().joined(separator: "/")
        return inbox.appending(queryItems: [URLQueryItem(name: "query", value: "repo:\(repository)")])
    }

    private func matchesRepository(_ url: URL) -> Bool {
        url.pathComponents.dropFirst().prefix(2).map { $0.lowercased() } == repository
    }

    private static func isRepository(_ path: [String]) -> Bool {
        path.count == 2 && path.allSatisfy { $0 != "." && $0 != ".." && $0.wholeMatch(of: /[a-zA-Z0-9_.-]+/) != nil }
    }

    private static func isHTTPS(_ url: URL, host: String) -> Bool {
        url.scheme == "https" && url.host == host && url.port == nil && url.user == nil
            && url.password == nil && url.query == nil && url.fragment == nil
    }

    private struct ReleaseResponse: Decodable {
        let htmlUrl: URL
    }
}

extension GitHubSubjectKind {
    func target(for url: String?) -> GitHubNotificationLink? {
        guard let url, let endpoint = URL(string: url) else { return nil }
        return GitHubNotificationLink(endpoint: endpoint, kind: self)
    }

    fileprivate var paths: (api: String, web: String?) {
        switch self {
        case .issue: ("issues", "issues")
        case .pullRequest: ("pulls", "pull")
        case .discussion: ("discussions", "discussions")
        case .commit: ("commits", "commit")
        case .workflowRun: ("actions/runs", "actions/runs")
        case .release: ("releases", nil)
        }
    }

    fileprivate func accepts(_ identifier: String) -> Bool {
        if self == .commit {
            return identifier.wholeMatch(of: /[0-9a-fA-F]{40}|[0-9a-fA-F]{64}/) != nil
        }
        return GitHubNotification.isNumericID(identifier)
    }
}
