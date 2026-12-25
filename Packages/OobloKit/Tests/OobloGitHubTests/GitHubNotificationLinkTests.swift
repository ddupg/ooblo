import AppKit
import Foundation
import OobloCore
import Testing

@testable import OobloGitHub

private struct ExactRoute {
    let type: String
    let apiPath: String
    let webPath: String
    let reference: String?

    init(type: String, apiPath: String, webPath: String, reference: String? = nil) {
        self.type = type
        self.apiPath = apiPath
        self.webPath = webPath
        self.reference = reference
    }
}

@Test func mapsKnownSubjectRoutesToTheirExactPages() throws {
    let revision = "1a23456789abcdef0123456789abcdef01234567"
    let fixtures: [ExactRoute] = [
        .init(type: "Discussion", apiPath: "discussions/13028", webPath: "discussions/13028", reference: "#13028"),
        .init(type: "Issue", apiPath: "issues/13324", webPath: "issues/13324", reference: "#13324"),
        .init(type: "PullRequest", apiPath: "pulls/7", webPath: "pull/7", reference: "#7"),
        .init(type: "Commit", apiPath: "commits/\(revision)", webPath: "commit/\(revision)"),
        .init(type: "WorkflowRun", apiPath: "actions/runs/123", webPath: "actions/runs/123"),
    ]
    for fixture in fixtures {
        let endpoint = "https://api.github.com/repos/lance-format/Lance/\(fixture.apiPath)"
        let row = try notification(type: fixture.type, endpoint: endpoint)
        let page = try #require(URL(string: "https://github.com/lance-format/lance/\(fixture.webPath)"))
        #expect(row.link == .direct(page), "\(fixture.type)")
        #expect(row.reference == fixture.reference, "\(fixture.type)")
        let supportsAuthor = fixture.type == "PullRequest" || fixture.type == "Issue"
        var details = fixture.reference.map { [InboxDetail.text($0)] } ?? []
        if supportsAuthor { details.append(.deferred(endpoint)) }
        #expect(GitHubSession.definition.inboxDetails(row) == details)
    }
}

@Test func fallsBackToTheRepositoryInboxWhenTheTargetCannotBeDetermined() throws {
    let api = "https://api.github.com/repos/lance-format/lance"
    let fixtures: [(type: String, endpoint: String?)] = [
        ("CheckSuite", nil), ("WorkflowRun", nil), ("RepositoryInvitation", nil),
        ("FutureType", "\(api)/issues/123"),
        ("Discussion", "https://api.github.com/repos/another/project/discussions/13028"),
        ("Discussion", "\(api)/pulls/13028"),
        ("Discussion", "\(api)/nested/discussions/13028"),
        ("Issue", "https://example.com/repos/lance-format/lance/issues/1"),
        ("Issue", "https://api.github.com/repos/another/project/issues/1"),
        ("Release", "https://api.github.com:444/repos/lance-format/lance/releases/42"),
        ("Release", "\(api)/releases/42?redirect=true"),
        ("Release", "https://["),
    ]
    for fixture in fixtures {
        let row = try notification(type: fixture.type, endpoint: fixture.endpoint)
        guard case .inbox(let url) = row.link else {
            Issue.record("Expected an inbox link for \(fixture.type)")
            continue
        }
        #expect(url.scheme == "https")
        #expect(url.host == "github.com")
        #expect(url.path == "/notifications")
        #expect(
            URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [
                URLQueryItem(name: "query", value: "repo:lance-format/lance")
            ])
        #expect(row.reference == nil)
        #expect(GitHubSession.definition.inboxDetails(row).isEmpty)
    }
}

@Test @MainActor func subjectIconsDoNotRequireLinksOrDependOnTheNotificationReason() throws {
    let fixtures = [
        ("Issue", "issue-opened", "Issue"),
        ("PullRequest", "git-pull-request", "Pull request"),
        ("Discussion", "comment-discussion", "Discussion"),
        ("Commit", "git-commit", "Commit"),
        ("WorkflowRun", "workflow", "Workflow run"),
        ("Release", "tag", "Release"),
    ]
    for (type, asset, label) in fixtures {
        for reason in ["subscribed", "review_requested"] {
            let row = try notification(type: type, endpoint: nil, reason: reason)
            let icon = try #require(row.icon)
            #expect(icon.label == label)
            guard case .asset(let name, let bundle) = icon.source else {
                Issue.record("Expected an Octicon for \(type)")
                continue
            }
            #expect(name == asset)
            #expect(bundle.image(forResource: name) != nil)
        }
    }
    let unknown = try notification(type: "FutureType", endpoint: nil)
    #expect(unknown.icon == nil)
}

@Test func fallsBackToGitHubInboxForInvalidRepositoryMetadata() throws {
    let row = try notification(type: "Unknown", endpoint: nil, repository: "../inbox")
    #expect(row.link == .inbox(try #require(URL(string: "https://github.com/notifications"))))
}

@Test func projectsGitHubReasonsWithoutChangingIntegrationMetadata() throws {
    let fixtures: [(raw: String, label: [InboxDetail])] = [
        ("subscribed", []),
        ("team_mention", [.text("Mentioned you")]),
        ("review_requested", [.text("Review requested")]),
    ]
    for fixture in fixtures {
        let row = try notification(type: "PullRequest", endpoint: nil, reason: fixture.raw)
        #expect(row.activityMetadata?.attributes["reason"] == fixture.raw)
        #expect(GitHubSession.definition.inboxDetails(row) == fixture.label)
    }
}

@Test func batchesAuthorsByAccountAndCachesAvailableAndMissingSubjects() async throws {
    let pull = item(id: "11", name: "shared", reason: "subscribed", updated: 55, isPull: true)
    let duplicate = item(id: "13", name: "shared", reason: "mention", updated: 56, isPull: true)
    let issue = item(id: "11", name: "shared", reason: "mention", updated: 55, isPull: false)
    let noAccess = item(id: "12", name: "private", reason: "subscribed", updated: 51, isPull: false)
    let workHTTP = HTTPStub([
        user(scopes: "repo"), .init(status: 200, body: "[\(pull),\(duplicate),\(noAccess)]"),
        .init(
            status: 200,
            body:
                #"{"data":{"item0":null,"item1":{"subject":{"author":{"login":"pull-author"}}}},"errors":[{"type":"NOT_FOUND","path":["item0"]}]}"#
        ),
    ])
    let personalHTTP = HTTPStub([
        user(20, login: "personal", scopes: "notifications, public_repo"), .init(status: 200, body: "[\(issue)]"),
        .init(status: 200, body: #"{"data":{"item0":{"subject":{"author":{"login":"issue-author"}}}}}"#),
    ])
    let work = try await GitHubSession.authenticate(token: "work-token", transport: workHTTP.transport)
    let personal = try await GitHubSession.authenticate(token: "personal-token", transport: personalHTTP.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(work)
    await coordinator.register(personal)
    try await waitForInbox { await coordinator.overview().unread.total == 4 }
    #expect(await workHTTP.requests.count == 2)
    #expect(await personalHTTP.requests.count == 2)

    let snapshot = await coordinator.snapshot()
    let workRegistration = try #require(snapshot.registration(for: work.account.id))
    let personalRegistration = try #require(snapshot.registration(for: personal.account.id))
    let pullEndpoint = "https://api.github.com/repos/demo/shared/pulls/7"
    let issueEndpoint = "https://api.github.com/repos/demo/shared/issues/7"
    let pullID = NotificationID(accountID: work.account.id, remoteID: "11")
    let pullRequest = InboxDetailRequest(id: pullID, key: pullEndpoint)
    let duplicateRequest = InboxDetailRequest(
        id: NotificationID(accountID: work.account.id, remoteID: "13"), key: pullEndpoint)
    let issueRequest = InboxDetailRequest(
        id: NotificationID(accountID: personal.account.id, remoteID: "11"), key: issueEndpoint)
    let unavailableRequest = InboxDetailRequest(
        id: NotificationID(accountID: work.account.id, remoteID: "12"),
        key: "https://api.github.com/repos/demo/private/issues/7")
    let workRequests: Set = [pullRequest, duplicateRequest, unavailableRequest]
    let expected = [pullRequest: "@pull-author", duplicateRequest: "@pull-author"]
    #expect(try await coordinator.resolveInboxDetails(workRequests, in: workRegistration) == expected)
    #expect(try await coordinator.resolveInboxDetails(workRequests, in: workRegistration) == expected)
    #expect(
        try await coordinator.resolveInboxDetails([issueRequest], in: personalRegistration)
            == [issueRequest: "@issue-author"])
    #expect(await coordinator.overview().unread.total == 4)

    try expectAuthorBatch(await workHTTP.requests.dropFirst(2))
    let personalLookups = await personalHTTP.requests.dropFirst(2)
    #expect(personalLookups.count == 1)
    #expect(personalLookups.first?.value(forHTTPHeaderField: "Authorization") == "Bearer personal-token")
}

private func expectAuthorBatch(_ requests: ArraySlice<URLRequest>) throws {
    let request = try #require(requests.first)
    #expect(requests.count == 1)
    #expect(request.url?.absoluteString == "https://api.github.com/graphql")
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer work-token")
    let body = try #require(request.httpBody)
    let decoded = try JSONDecoder().decode(GraphQLTestRequest.self, from: body)
    #expect(decoded.variables == ["owner0": "demo", "repo0": "private", "owner1": "demo", "repo1": "shared"])
    #expect(decoded.query.contains("issue(number: 7) { author { login } }"))
    #expect(decoded.query.contains("pullRequest(number: 7) { author { login } }"))
}

@Test func rejectsAuthorRequestsForDifferentSubjectsOrAccounts() async throws {
    let pull = item(id: "11", name: "shared", reason: "subscribed", updated: 55, isPull: true)
    let http = HTTPStub([user(scopes: "repo"), .init(status: 200, body: "[\(pull)]")])
    let work = try await GitHubSession.authenticate(token: "token", transport: http.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(work)
    try await waitForInbox { await coordinator.overview().unread.total == 1 }
    let snapshot = await coordinator.snapshot()
    let workRegistration = try #require(snapshot.registration(for: work.account.id))
    let pullID = NotificationID(accountID: work.account.id, remoteID: "11")
    let issueEndpoint = "https://api.github.com/repos/demo/shared/issues/7"
    let foreign = AccountID(providerID: work.account.id.providerID, stableID: "20")
    let issueRequest = InboxDetailRequest(id: NotificationID(accountID: foreign, remoteID: "11"), key: issueEndpoint)
    let wrongSubject = InboxDetailRequest(id: pullID, key: issueEndpoint)
    #expect(try await coordinator.resolveInboxDetails([wrongSubject], in: workRegistration).isEmpty)
    await #expect(throws: ProviderSessionError.wrongAccount) {
        try await work.resolveInboxDetails([issueRequest])
    }
    await #expect(throws: GitHubError.invalidResponse) {
        try await work.resolveInboxDetails([
            InboxDetailRequest(id: pullID, key: "https://example.com/repos/demo/shared/pulls/7")
        ])
    }

    #expect(await http.requests.count == 2)
}

@Test func authorCacheIsDiscardedWhenCredentialsAreReplaced() async throws {
    let pull = item(id: "11", name: "shared", reason: "subscribed", updated: 55, isPull: true)
    let original = HTTPStub([
        user(scopes: "repo"), .init(status: 200, body: "[\(pull)]"),
        .init(status: 200, body: #"{"data":{"item0":{"subject":{"author":{"login":"creator"}}}}}"#),
    ])
    let first = try await GitHubSession.authenticate(token: "first", transport: original.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(first)
    try await waitForInbox { await coordinator.overview().unread.total == 1 }
    let before = await coordinator.snapshot()
    let firstRegistration = try #require(before.registration(for: first.account.id))
    let request = InboxDetailRequest(
        id: NotificationID(accountID: first.account.id, remoteID: "11"),
        key: "https://api.github.com/repos/demo/shared/pulls/7")
    #expect(try await coordinator.resolveInboxDetails([request], in: firstRegistration) == [request: "@creator"])

    let replacement = HTTPStub([user()])
    let second = try await GitHubSession.authenticate(token: "replacement", transport: replacement.transport)
    await coordinator.register(second)
    let after = await coordinator.snapshot()
    let secondRegistration = try #require(after.registration(for: second.account.id))
    #expect(try await coordinator.resolveInboxDetails([request], in: secondRegistration).isEmpty)
    await #expect(throws: NotificationLinkError.unavailable) {
        try await coordinator.resolveInboxDetails([request], in: firstRegistration)
    }
    #expect(await replacement.requests.map { $0.url?.path } == ["/user"])
}

@Test func cancelledAuthorBatchDoesNotPopulateTheCache() async throws {
    let pull = item(id: "11", name: "shared", reason: "subscribed", updated: 55, isPull: true)
    let http = HTTPStub([
        user(scopes: "repo"), .init(status: 200, body: "[\(pull)]"),
        .init(
            status: 200, body: #"{"data":{"item0":{"subject":{"author":{"login":"cancelled"}}}}}"#,
            delay: .seconds(30)),
        .init(status: 200, body: #"{"data":{"item0":{"subject":{"author":{"login":"creator"}}}}}"#),
    ])
    let session = try await GitHubSession.authenticate(token: "token", transport: http.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(session)
    try await waitForInbox { await coordinator.overview().unread.total == 1 }
    let snapshot = await coordinator.snapshot()
    let registration = try #require(snapshot.registration(for: session.account.id))
    let request = InboxDetailRequest(
        id: NotificationID(accountID: session.account.id, remoteID: "11"),
        key: "https://api.github.com/repos/demo/shared/pulls/7")
    let lookup = Task { try await coordinator.resolveInboxDetails([request], in: registration) }
    defer { lookup.cancel() }
    try await waitForInbox { await http.requests.count == 3 }
    lookup.cancel()
    await #expect(throws: CancellationError.self) { try await lookup.value }
    #expect(try await coordinator.resolveInboxDetails([request], in: registration) == [request: "@creator"])
    #expect(await http.requests.count == 4)
}

@Test func notificationsOnlyCredentialsKeepSyncAndSkipAuthorRequests() async throws {
    let fixture = HTTPStub([user(), .init(status: 200, body: "[]")])
    let session = try await GitHubSession.authenticate(token: "notifications-only", transport: fixture.transport)
    _ = try await session.sync(validator: nil)
    let request = InboxDetailRequest(
        id: NotificationID(accountID: session.account.id, remoteID: "11"),
        key: "https://api.github.com/repos/demo/shared/pulls/7")
    #expect(try await session.resolveInboxDetails([request]).isEmpty)
    #expect(await fixture.requests.map { $0.url?.path } == ["/user", "/notifications"])
}

private struct GraphQLTestRequest: Decodable {
    let query: String
    let variables: [String: String]
}

private func notification(
    type: String, endpoint: String?, repository: String = "lance-format/lance", reason: String = "subscribed"
) throws -> InboxNotification {
    let data = try JSONSerialization.data(withJSONObject: [
        "id": "42", "reason": reason, "unread": true, "updated_at": "2026-12-21T12:00:00Z",
        "repository": ["id": 42, "full_name": repository],
        "subject": [
            "title": "[VOTE] Release Candidate v16.0.0-rc.2", "type": type, "url": endpoint as Any? ?? NSNull(),
        ],
    ])
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    decoder.dateDecodingStrategy = .iso8601
    let account = AccountID(providerID: GitHubSession.definition.id, stableID: "10")
    let item = try decoder.decode(GitHubNotification.self, from: data)
    return item.inboxNotification(for: account, repositoryURL: item.repository.webURL)
}
