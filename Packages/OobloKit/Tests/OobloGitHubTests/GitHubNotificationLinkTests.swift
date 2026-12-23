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

@Test func fetchesAuthorsOnDemandForTheExactSubjectAndAccount() async throws {
    let pull = item(id: "11", name: "shared", reason: "subscribed", updated: 55, isPull: true)
    let issue = item(id: "11", name: "shared", reason: "mention", updated: 55, isPull: false)
    let noAccess = item(id: "12", name: "private", reason: "subscribed", updated: 51, isPull: false)
    let workHTTP = HTTPStub([
        user(), .init(status: 200, body: "[\(pull),\(noAccess)]"),
        .init(status: 200, body: #"{"user":{"login":"pull-author"},"assignee":{"login":"someone-else"}}"#),
        .init(status: 404),
    ])
    let personalHTTP = HTTPStub([
        user(20, login: "personal"), .init(status: 200, body: "[\(issue)]"),
        .init(status: 200, body: #"{"user":{"login":"issue-author"}}"#),
    ])
    let work = try await GitHubSession.authenticate(token: "work-token", transport: workHTTP.transport)
    let personal = try await GitHubSession.authenticate(token: "personal-token", transport: personalHTTP.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(work)
    await coordinator.register(personal)
    try await waitForInbox { await coordinator.overview().unread.total == 3 }
    #expect(await workHTTP.requests.count == 2)
    #expect(await personalHTTP.requests.count == 2)

    let pullID = NotificationID(accountID: work.account.id, remoteID: "11")
    let issueID = NotificationID(accountID: personal.account.id, remoteID: "11")
    let noAccessID = NotificationID(accountID: work.account.id, remoteID: "12")
    let pullEndpoint = "https://api.github.com/repos/demo/shared/pulls/7"
    let issueEndpoint = "https://api.github.com/repos/demo/shared/issues/7"
    let privateEndpoint = "https://api.github.com/repos/demo/private/issues/7"
    #expect(try await coordinator.resolveInboxDetail(issueEndpoint, for: pullID) == nil)
    await #expect(throws: ProviderSessionError.wrongAccount) {
        try await work.resolveInboxDetail(pullEndpoint, for: issueID)
    }
    await #expect(throws: GitHubError.invalidResponse) {
        try await work.resolveInboxDetail("https://example.com/repos/demo/shared/pulls/7", for: pullID)
    }
    #expect(try await coordinator.resolveInboxDetail(pullEndpoint, for: pullID) == "@pull-author")
    #expect(try await coordinator.resolveInboxDetail(issueEndpoint, for: issueID) == "@issue-author")
    await #expect(throws: GitHubError.httpStatus(404)) {
        try await coordinator.resolveInboxDetail(privateEndpoint, for: noAccessID)
    }
    #expect(await coordinator.overview().unread.total == 3)
    let workLookups = await workHTTP.requests.dropFirst(2)
    #expect(workLookups.compactMap { $0.url?.absoluteString } == [pullEndpoint, privateEndpoint])
    #expect(workLookups.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer work-token" })
    let personalLookups = await personalHTTP.requests.dropFirst(2)
    #expect(personalLookups.compactMap { $0.url?.absoluteString } == [issueEndpoint])
    #expect(personalLookups.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer personal-token" })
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
