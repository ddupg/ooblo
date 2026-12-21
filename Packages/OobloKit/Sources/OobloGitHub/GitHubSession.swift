import Foundation
import OobloCore

/// A GitHub.com connection authenticated with a classic personal access token.
/// The minimum scope is `notifications`. The caller owns credential persistence.
public struct GitHubSession: ProviderSession {
    static let repositoryGroupingID = "repository"

    public static let definition = ProviderDefinition(
        id: ProviderID("github"),
        name: "GitHub",
        groupingDefinitions: [
            GroupingDefinition(id: repositoryGroupingID, name: "Repository", icon: "repo", isDefault: true)
        ]
    )

    public let account: NotificationAccount
    public var provider: ProviderDefinition { Self.definition }
    private let client: GitHubClient

    public static func authenticate(token: String) async throws -> Self {
        try await authenticate(token: token, transport: GitHubClient.transport(using: httpSession))
    }

    private static let httpSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func authenticate(token: String, transport: @escaping GitHubClient.Transport) async throws -> Self {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ProviderSessionError.authenticationRequired
        }
        let client = GitHubClient(token: token, transport: transport)
        let (data, response) = try await client.request(GitHubClient.origin.appending(path: "user"), accepting: [200])
        let scopes = (response.value(forHTTPHeaderField: "X-OAuth-Scopes") ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard scopes.contains("notifications") || scopes.contains("repo") else {
            throw GitHubError.missingNotificationsScope
        }
        let user = try JSONDecoder().decode(User.self, from: data)
        let account = NotificationAccount(
            id: AccountID(providerID: definition.id, stableID: String(user.id)), name: user.login)
        return Self(account: account, client: client)
    }

    public func sync(validator: String?) async throws -> NotificationSyncResult {
        let endpoint = GitHubClient.origin.appending(path: "notifications")
        let firstPage = endpoint.appending(queryItems: [
            URLQueryItem(name: "all", value: "true"),
            URLQueryItem(name: "is_done", value: "false"),
            URLQueryItem(name: "per_page", value: "100"),
        ])
        let (data, response) = try await client.request(
            firstPage, validator: validator, accepting: validator == nil ? [200] : [200, 304])
        let pollInterval = response.value(forHTTPHeaderField: "X-Poll-Interval")
            .flatMap(Int.init).flatMap { $0 > 0 ? Duration.seconds($0) : nil }
        let lastModified = response.value(forHTTPHeaderField: "Last-Modified")
        if response.statusCode == 304 {
            return NotificationSyncResult(
                update: .unchanged, validator: lastModified ?? validator, pollInterval: pollInterval)
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        var page = try decoder.decode([GitHubNotification].self, from: data)
        var pageResponse = response
        var visited = Set([firstPage])
        var notifications: [InboxNotification] = []
        var repositories: [String: GroupDescriptor] = [:]
        while true {
            for item in page {
                let descriptor = item.repository.descriptor
                if repositories[descriptor.id] == nil {
                    repositories[descriptor.id] = descriptor
                }
                notifications.append(item.inboxNotification(for: account.id))
            }
            guard let next = try nextPage(after: pageResponse, endpoint: endpoint) else { break }
            guard visited.insert(next).inserted else { throw GitHubError.invalidPagination }
            let (data, response) = try await client.request(next, accepting: [200])
            page = try decoder.decode([GitHubNotification].self, from: data)
            pageResponse = response
        }

        let snapshot = try NotificationSnapshot(
            accountID: account.id, notifications: notifications,
            groupDescriptors: [Self.repositoryGroupingID: Array(repositories.values)])
        return NotificationSyncResult(update: .snapshot(snapshot), validator: lastModified, pollInterval: pollInterval)
    }

    public func perform(
        _ operation: NotificationOperation, on ids: Set<NotificationID>
    ) async -> NotificationActionResults {
        var results: NotificationActionResults = [:]
        var interrupted: (any Error)?
        for id in ids.sorted(by: { $0.remoteID < $1.remoteID }) {
            guard id.accountID == account.id else {
                results[id] = .failure(ProviderSessionError.wrongAccount)
                continue
            }
            guard case .markRead = operation else {
                results[id] = .failure(ProviderSessionError.unsupportedOperation)
                continue
            }
            guard GitHubNotification.isNumericID(id.remoteID) else {
                results[id] = .failure(GitHubError.invalidThreadID)
                continue
            }
            if let interrupted {
                results[id] = .failure(interrupted)
                continue
            }

            let url = GitHubClient.origin.appending(path: "notifications/threads").appending(path: id.remoteID)
            do {
                _ = try await client.request(url, method: "PATCH", accepting: [205, 304])
                results[id] = .success(())
            } catch {
                results[id] = .failure(error)
                switch error {
                case ProviderSessionError.authenticationRequired, ProviderSessionError.rateLimited,
                    is CancellationError:
                    interrupted = error
                default:
                    break
                }
            }
        }
        return results
    }

    private func nextPage(after response: HTTPURLResponse, endpoint: URL) throws -> URL? {
        guard let links = response.value(forHTTPHeaderField: "Link"),
            let match = links.firstMatch(of: #/<([^>]+)>\s*;\s*rel="next"/#)
        else { return nil }
        guard let url = URL(string: String(match.1)), url.scheme == endpoint.scheme,
            url.host == endpoint.host, url.port == endpoint.port, url.path == endpoint.path,
            url.user == nil, url.password == nil, url.fragment == nil
        else { throw GitHubError.invalidPagination }
        return url
    }

    private struct User: Decodable {
        let id: Int64
        let login: String
    }
}
