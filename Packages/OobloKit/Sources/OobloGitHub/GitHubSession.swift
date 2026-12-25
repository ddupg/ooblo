import Foundation
import OobloCore

/// A GitHub.com connection authenticated with a classic personal access token.
/// The minimum scope is `notifications`. The caller owns credential persistence.
public actor GitHubSession: ProviderSession {
    static let repositoryGroupingID = "repository"

    public static let definition = ProviderDefinition(
        id: ProviderID("github"),
        name: "GitHub",
        supportsReadStatus: true, filterReasons: [.mention, .reviewRequested],
        activityFields: GitHubActivityMetadata.fields,
        groupingDefinitions: [
            GroupingDefinition(
                id: repositoryGroupingID, name: "Repository", icon: "repo", isDefault: true,
                supportsScopedMarkRead: true)
        ],
        supportsAccountMarkRead: true,
        inboxDetails: GitHubActivityMetadata.inboxDetails
    )

    public nonisolated let account: NotificationAccount
    public nonisolated var provider: ProviderDefinition { Self.definition }
    private let client: GitHubClient
    // Nil until a restored credential has been verified against this account.
    private var hasRepositoryScope: Bool?
    private var nextWrite: ContinuousClock.Instant?
    #if DEBUG
        private(set) var pollMetrics = GitHubPollMetrics()
    #endif

    private init(account: NotificationAccount, client: GitHubClient, hasRepositoryScope: Bool?) {
        self.account = account
        self.client = client
        self.hasRepositoryScope = hasRepositoryScope
    }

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
        let client = try makeClient(token, transport: transport)
        let verified = try await verifiedAccount(using: client)
        return Self(
            account: verified.account, client: client, hasRepositoryScope: verified.hasRepositoryScope)
    }

    /// Restore Keychain metadata while offline. Validate the token against that identity before use.
    public static func restore(_ account: NotificationAccount, token: String) throws -> Self {
        try restore(account, token: token, transport: GitHubClient.transport(using: httpSession))
    }

    static func restore(
        _ account: NotificationAccount, token: String, transport: @escaping GitHubClient.Transport
    ) throws -> Self {
        guard account.id.providerID == definition.id else { throw ProviderSessionError.wrongAccount }
        return Self(
            account: account, client: try makeClient(token, transport: transport), hasRepositoryScope: nil)
    }

    private static func makeClient(
        _ input: String, transport: @escaping GitHubClient.Transport
    ) throws -> GitHubClient {
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, token.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ProviderSessionError.authenticationRequired
        }
        return GitHubClient(token: token, transport: transport)
    }

    private static func verifiedAccount(
        using client: GitHubClient
    ) async throws -> (account: NotificationAccount, hasRepositoryScope: Bool) {
        let (data, response) = try await client.request(GitHubClient.origin.appending(path: "user"), accepting: [200])
        let scopes = (response.value(forHTTPHeaderField: "X-OAuth-Scopes") ?? "")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard scopes.contains("notifications") || scopes.contains("repo") else {
            throw GitHubError.missingNotificationsScope
        }
        let user = try JSONDecoder().decode(User.self, from: data)
        let account = NotificationAccount(
            id: AccountID(providerID: definition.id, stableID: String(user.id)), name: user.login)
        return (account, scopes.contains("repo") || scopes.contains("public_repo"))
    }

    private func verifyRestoredCredentials() async throws {
        guard hasRepositoryScope == nil else { return }
        do {
            let authenticated = try await Self.verifiedAccount(using: client)
            guard account.id == authenticated.account.id else { throw ProviderSessionError.authenticationRequired }
            hasRepositoryScope = authenticated.hasRepositoryScope
        } catch GitHubError.missingNotificationsScope {
            throw ProviderSessionError.authenticationRequired
        }
    }

    public func sync(validator: String?) async throws -> NotificationSyncResult {
        try await sync(validator: validator, includingRead: true)
    }

    public func sync(validator: String?, includingRead: Bool) async throws -> NotificationSyncResult {
        #if DEBUG
            pollMetrics.begin()
            var completed = false
            defer { pollMetrics.finish(completed: completed, includingRead: includingRead) }
        #endif
        let result = try await fetchInbox(validator: validator, includingRead: includingRead)
        #if DEBUG
            completed = true
        #endif
        return result
    }

    private func fetchInbox(validator: String?, includingRead: Bool) async throws -> NotificationSyncResult {
        try await verifyRestoredCredentials()
        let endpoint = GitHubClient.origin.appending(path: "notifications")
        let firstPage = endpoint.appending(queryItems: [
            URLQueryItem(name: "all", value: includingRead ? "true" : "false"),
            URLQueryItem(name: "is_done", value: "false"),
            URLQueryItem(name: "per_page", value: "100"),
        ])
        let (data, response) = try await readPage(firstPage, validator: validator)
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
                let key = String(item.repository.id)
                let descriptor: GroupDescriptor
                if let cached = repositories[key], cached.title == item.repository.fullName {
                    descriptor = cached
                } else {
                    // A rename can straddle pages. Keep the newest group title and the row's own URL.
                    descriptor = item.repository.descriptor
                    if repositories[key] == nil { repositories[key] = descriptor }
                }
                notifications.append(item.inboxNotification(for: account.id, repositoryURL: descriptor.url))
            }
            guard let next = try nextPage(after: pageResponse, endpoint: endpoint) else { break }
            guard visited.insert(next).inserted else { throw GitHubError.invalidPagination }
            let (data, response) = try await readPage(next)
            page = try decoder.decode([GitHubNotification].self, from: data)
            pageResponse = response
        }

        let snapshot = try NotificationSnapshot(
            accountID: account.id, notifications: notifications,
            groupDescriptors: [Self.repositoryGroupingID: Array(repositories.values)])
        return NotificationSyncResult(update: .snapshot(snapshot), validator: lastModified, pollInterval: pollInterval)
    }

    private func readPage(_ url: URL, validator: String? = nil) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await client.request(
            url, validator: validator, accepting: validator == nil ? [200] : [200, 304])
        #if DEBUG
            pollMetrics.received(statusCode: response.statusCode, bodyBytes: data.count)
        #endif
        return (data, response)
    }

    public func resolveLink(_ endpoint: URL, for id: NotificationID) async throws -> URL {
        guard id.accountID == account.id else { throw ProviderSessionError.wrongAccount }
        guard let release = GitHubNotificationLink(endpoint: endpoint, kind: .release) else {
            throw GitHubError.invalidResponse
        }
        try await verifyRestoredCredentials()
        let (data, _) = try await client.request(endpoint, accepting: [200])
        return try release.releaseWebURL(from: data)
    }

    public func resolveInboxDetails(_ requests: [InboxDetailRequest]) async throws -> [String: String] {
        guard requests.allSatisfy({ $0.id.accountID == account.id }) else { throw ProviderSessionError.wrongAccount }
        guard !requests.isEmpty, hasRepositoryScope != false else { return [:] }
        let query = try GitHubAuthorQuery(keys: requests.map(\.key))
        try await verifyRestoredCredentials()
        guard hasRepositoryScope == true else { return [:] }
        let (data, response) = try await client.request(
            GitHubClient.origin.appending(path: "graphql"), method: "POST", body: query.body, accepting: [200])
        return try query.authors(from: data, response: response)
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

extension GitHubSession {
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
                _ = try await write(url, method: "PATCH", accepting: [205, 304])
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

    public func markRead(
        in scope: MarkReadScope, through cutoff: Date, group: GroupDescriptor?
    ) async throws -> ScopedMarkReadResult {
        guard scope.accountID == account.id else { throw ProviderSessionError.wrongAccount }
        let endpoint: URL
        let read: Bool?
        switch scope {
        case .account:
            endpoint = GitHubClient.origin.appending(path: "notifications")
            read = true
        case .group(_, let dimension, let id):
            guard dimension == Self.repositoryGroupingID, let group, group.id == id,
                GitHubNotificationLink.repositoryWebURL(fullName: group.title) != nil
            else { throw ProviderSessionError.unsupportedOperation }
            endpoint = GitHubClient.origin.appending(path: "repos/\(group.title)/notifications")
            read = nil
        }
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let body = try encoder.encode(MarkReadBody(lastReadAt: cutoff.ISO8601Format(), read: read))
        let response = try await write(endpoint, method: "PUT", body: body, accepting: [202, 205, 304])
        return response.statusCode == 205 ? .completed : .awaitingSync
    }

    private struct MarkReadBody: Encodable {
        let lastReadAt: String
        let read: Bool?
    }

    private func write(
        _ endpoint: URL, method: String, body: Data? = nil, accepting: Set<Int>
    ) async throws -> HTTPURLResponse {
        try await verifyRestoredCredentials()
        // Space mutating requests across both scoped and individual submissions.
        if let nextWrite { try await ContinuousClock().sleep(until: nextWrite) }
        try Task.checkCancellation()
        defer { nextWrite = .now + .seconds(1) }
        #if DEBUG
            pollMetrics.recordWrite()
        #endif
        let (_, response) = try await client.request(endpoint, method: method, body: body, accepting: accepting)
        return response
    }
}
