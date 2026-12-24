import Foundation
import OobloCore
import Testing

@testable import OobloGitHub

func item(
    id: String, name: String, reason: String, updated: Int, isPull: Bool, unread: Bool = true, repositoryID: Int = 42
) -> String {
    let subjectType = isPull ? "PullRequest" : "Issue"
    let route = isPull ? "pulls" : "issues"
    return """
        {"id":"\(id)","reason":"\(reason)","unread":\(unread),"updated_at":"2026-01-02T03:04:\(updated)Z",
         "repository":{"id":\(repositoryID),"full_name":"demo/\(name)","html_url":"https://github.com/demo/\(name)"},
         "subject":{"title":"Thread \(id)","type":"\(subjectType)","url":"https://api.github.com/repos/demo/\(name)/\(route)/7"}}
        """
}

private let nextPage = "https://api.github.com/notifications?all=true&is_done=false&per_page=100&page=2"
private let lastModified = "Fri, 02 Jan 2026 03:04:59 GMT"

@Test func usesStableUserIdentityAndChecksScope() async throws {
    let fixture = HTTPStub([user(), user(login: "renamed", scopes: "repo, read:user"), user(scopes: "read:user")])
    let before = try await GitHubSession.authenticate(token: " synthetic ", transport: fixture.transport)
    let after = try await GitHubSession.authenticate(token: "replacement", transport: fixture.transport)
    #expect(before.account.id == after.account.id)
    #expect(after.account.name == "renamed")
    #expect(await fixture.requests.first?.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic")
    await #expect(throws: GitHubError.missingNotificationsScope) {
        try await GitHubSession.authenticate(token: "wrong-scope", transport: fixture.transport)
    }
}

#if DEBUG
    private func expectPoll(_ session: GitHubSession, status: Int, pages: Int, bytes: Int) async {
        let metrics = await session.pollMetrics
        #expect(metrics.status == status)
        #expect(metrics.pages == pages)
        #expect(metrics.bytes == bytes)
        #expect(!metrics.followsWrite)
    }
#endif

@Test func appliesAllPagesAndRetainsSnapshotOn304() async throws {
    let pull = item(id: "11", name: "renamed", reason: "team_mention", updated: 55, isPull: true)
    let issue = item(id: "12", name: "old", reason: "review_requested", updated: 51, isPull: false, unread: false)
    let fixture = HTTPStub([
        user(),
        .init(
            status: 200,
            headers: ["Link": "<\(nextPage)>; rel=\"next\"", "Last-Modified": lastModified, "X-Poll-Interval": "93"],
            body: "[\(pull)]"),
        .init(status: 200, body: "[\(issue),\(pull)]"),
        .init(status: 304, headers: ["X-Poll-Interval": "120"]),
    ])
    let session = try await GitHubSession.authenticate(token: "octocat-token", transport: fixture.transport)
    var store = NotificationStore()
    let registration = store.register(session.account, provider: session.provider)
    let snapshot = try await session.sync(validator: "previous")
    #if DEBUG
        await expectPoll(session, status: 200, pages: 2, bytes: "[\(pull)][\(issue),\(pull)]".utf8.count)
    #endif
    let applied = store.apply(snapshot, to: registration)
    #expect(applied)
    #expect(snapshot.validator == lastModified)
    #expect(snapshot.pollInterval == .seconds(93))
    let group = try #require(store.inbox().groups.first)
    #expect(group.descriptor?.id == "42")
    #expect(group.descriptor?.title == "demo/renamed")
    let rows = group.notificationIDs.compactMap(store.notification)
    #expect(rows.map(\.reason) == [.mention, .reviewRequested])
    checkActivity(rows)
    #expect(rows.map(\.reference) == ["#7", "#7"])
    #expect(
        rows.map(\.link) == [
            .direct(try #require(URL(string: "https://github.com/demo/renamed/pull/7"))),
            .direct(try #require(URL(string: "https://github.com/demo/old/issues/7"))),
        ])
    #expect(store.unreadSummary().total == 1)

    let unchanged = try await session.sync(validator: snapshot.validator)
    #if DEBUG
        await expectPoll(session, status: 304, pages: 1, bytes: 0)
    #endif
    let reused = store.apply(unchanged, to: registration)
    #expect(reused)
    #expect(store.unreadSummary().total == 1)
    #expect(unchanged.pollInterval == .seconds(120))
    #expect(unchanged.validator == lastModified)
    let requests = await fixture.requests
    #expect(requests[1].value(forHTTPHeaderField: "If-Modified-Since") == "previous")
    #expect(requests[2].url?.absoluteString == nextPage)
    #expect(requests[2].value(forHTTPHeaderField: "If-Modified-Since") == nil)
    #expect(requests[3].value(forHTTPHeaderField: "If-Modified-Since") == lastModified)
}

@Test func resolvesTheExactReleaseOnDemandUsingTheNotificationAccount() async throws {
    let endpoint = try #require(URL(string: "https://api.github.com/repos/demo/shared/releases/42"))
    let page = "https://github.com/demo/shared/releases/tag/preview%2Fv17.0.0-beta.3"
    let release = """
        {"id":"11","reason":"subscribed","unread":true,"updated_at":"2026-01-02T03:04:55Z",
         "repository":{"id":42,"full_name":"demo/shared","html_url":"https://github.com/demo/shared"},
         "subject":{"title":"17.0 Beta 3","type":"Release","url":"\(endpoint)"}}
        """
    let pull = item(id: "11", name: "shared", reason: "mention", updated: 55, isPull: true)
    let workHTTP = HTTPStub([user(), .init(status: 200, body: "[\(pull)]")])
    let personalHTTP = HTTPStub([
        user(20, login: "personal"), .init(status: 200, body: "[\(release)]"),
        .init(status: 502), .init(status: 200, body: #"{"html_url":"\#(page)"}"#),
    ])
    let work = try await GitHubSession.authenticate(token: "work-token", transport: workHTTP.transport)
    let personal = try await GitHubSession.authenticate(token: "personal-token", transport: personalHTTP.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(work)
    await coordinator.register(personal)
    try await waitForInbox { await coordinator.overview().unread.total == 2 }

    let workID = NotificationID(accountID: work.account.id, remoteID: "11")
    let personalID = NotificationID(accountID: personal.account.id, remoteID: "11")
    let row = try #require(await coordinator.snapshot().notification(personalID))
    #expect(row.link == .deferred(endpoint))
    #expect(row.reference == nil)
    #expect(await personalHTTP.requests.count == 2)
    #expect(try await coordinator.resolveLink(for: workID).absoluteString == "https://github.com/demo/shared/pull/7")

    await #expect(throws: GitHubError.httpStatus(502)) { try await coordinator.resolveLink(for: personalID) }
    #expect(try await coordinator.resolveLink(for: personalID).absoluteString == page)
    #expect(await coordinator.overview().unread.total == 2)
    #expect(await workHTTP.requests.count == 2)
    let lookups = await personalHTTP.requests.dropFirst(2)
    #expect(lookups.count == 2)
    #expect(lookups.allSatisfy { $0.url == endpoint && $0.httpMethod == "GET" })
    #expect(lookups.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer personal-token" })
}

@Test func validatesReleaseLinksBeforeRequestingOrOpeningThem() async throws {
    let fixture = HTTPStub([
        user(), .init(status: 200, body: #"{"html_url":"https://github.com/another/repo/releases/tag/v1"}"#),
    ])
    let session = try await GitHubSession.authenticate(token: "synthetic", transport: fixture.transport)
    let id = NotificationID(accountID: session.account.id, remoteID: "11")
    let foreignAccount = AccountID(providerID: session.provider.id, stableID: "20")
    let foreignID = NotificationID(accountID: foreignAccount, remoteID: id.remoteID)
    let endpoint = try #require(URL(string: "https://api.github.com/repos/demo/shared/releases/42"))
    let foreignEndpoint = try #require(URL(string: "https://example.com/repos/demo/shared/releases/42"))

    await #expect(throws: ProviderSessionError.wrongAccount) { try await session.resolveLink(endpoint, for: foreignID) }
    await #expect(throws: GitHubError.invalidResponse) { try await session.resolveLink(foreignEndpoint, for: id) }
    #expect(await fixture.requests.count == 1)
    await #expect(throws: GitHubError.invalidResponse) { try await session.resolveLink(endpoint, for: id) }
    #expect(await fixture.requests.count == 2)
}

@Test func failsTheWholeSyncWhenALaterPageFails() async throws {
    let fixture = HTTPStub([
        user(), .init(status: 200, headers: ["Link": "<\(nextPage)>; rel=\"next\""], body: "[]"), .init(status: 502),
    ])
    let session = try await GitHubSession.authenticate(token: "test-token", transport: fixture.transport)
    await #expect(throws: GitHubError.httpStatus(502)) {
        try await session.sync(validator: nil)
    }
}

@Test func rejectsCrossOriginAndCyclicPagination() async throws {
    let fixture = HTTPStub([
        user(),
        .init(status: 200, headers: ["Link": "<https://example.com/notifications?page=2>; rel=\"next\""], body: "[]"),
        .init(status: 200, headers: ["Link": "<\(nextPage)>; rel=\"next\""], body: "[]"),
        .init(status: 200, headers: ["Link": "<\(nextPage)>; rel=\"next\""], body: "[]"),
    ])
    let session = try await GitHubSession.authenticate(token: "test-token", transport: fixture.transport)
    for _ in 0..<2 {
        await #expect(throws: GitHubError.invalidPagination) {
            try await session.sync(validator: nil)
        }
    }
    #expect(await fixture.requests.count == 4)
}

@Test func distinguishesAuthenticationRateLimitAndPermissionErrors() async throws {
    let fixture = HTTPStub([
        user(), .init(status: 401),
        user(), .init(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "2000000000"]),
        user(), .init(status: 403, body: #"{"message":"You have exceeded a secondary rate limit."}"#),
        user(), .init(status: 403),
    ])
    func sync() async throws {
        let session = try await GitHubSession.authenticate(token: "test-token", transport: fixture.transport)
        _ = try await session.sync(validator: nil)
    }
    await #expect(throws: ProviderSessionError.authenticationRequired) { try await sync() }
    await #expect(throws: ProviderSessionError.rateLimited(retryAt: Date(timeIntervalSince1970: 2_000_000_000))) {
        try await sync()
    }
    await #expect(throws: ProviderSessionError.rateLimited(retryAt: nil)) { try await sync() }
    await #expect(throws: GitHubError.httpStatus(403)) { try await sync() }
}

@Test(arguments: [true, false])
func throttlingIsSharedAcrossLinkLookupsAndWrites(lookupFirst: Bool) async throws {
    let release = """
        [{"id":"11","reason":"subscribed","unread":true,"updated_at":"2026-01-02T03:04:55Z",
          "repository":{"id":42,"full_name":"demo/shared"},
          "subject":{"title":"v1","type":"Release","url":"https://api.github.com/repos/demo/shared/releases/42"}}]
        """
    let fixture = HTTPStub([
        user(), .init(status: 200, body: release), .init(status: 429, headers: ["Retry-After": "3600"]),
    ])
    let session = try await GitHubSession.authenticate(token: "test-token", transport: fixture.transport)
    let id = NotificationID(accountID: session.account.id, remoteID: "11")
    let coordinator = NotificationCoordinator()
    await coordinator.register(session)
    try await waitForInbox { await coordinator.overview().unread.total == 1 }
    func lookup() async throws {
        _ = try await coordinator.resolveLink(for: id)
    }
    func write() async throws {
        try #require(await coordinator.markRead([id])[id]).get()
    }
    await #expect(throws: ProviderSessionError.self) {
        if lookupFirst { try await lookup() } else { try await write() }
    }
    #expect(await coordinator.overview().accounts[session.account.id] == .retrying)
    await #expect(throws: ProviderSessionError.rateLimited(retryAt: nil)) {
        if lookupFirst { try await write() } else { try await lookup() }
    }
    #expect(await fixture.requests.count == 3)
}

@Test func writesOnlyExactThreadsWithTheirOwnAccountCredentials() async throws {
    let thread = item(id: "11", name: "shared", reason: "mention", updated: 55, isPull: true)
    let fixture = HTTPStub([
        user(), user(20, login: "other"), .init(status: 200, body: "[\(thread)]"),
        .init(status: 200, body: "[\(thread)]"),
        .init(status: 205), .init(status: 404), .init(status: 304),
    ])
    let first = try await GitHubSession.authenticate(token: "first", transport: fixture.transport)
    let second = try await GitHubSession.authenticate(token: "second", transport: fixture.transport)
    var store = NotificationStore()
    let firstRegistration = store.register(first.account, provider: first.provider)
    let secondRegistration = store.register(second.account, provider: second.provider)
    store.apply(try await first.sync(validator: nil), to: firstRegistration)
    store.apply(try await second.sync(validator: nil), to: secondRegistration)
    #expect(store.inbox().groups.count == 2)
    let id = NotificationID(accountID: first.account.id, remoteID: "11")
    let missing = NotificationID(accountID: first.account.id, remoteID: "12")
    let foreign = NotificationID(accountID: second.account.id, remoteID: "11")
    let invalid = NotificationID(accountID: first.account.id, remoteID: "../")
    let start = ContinuousClock.now
    let results = await first.perform(.markRead, on: [id, missing, foreign, invalid])
    #expect(start.duration(to: .now) >= .seconds(1))
    try #require(results[id]).get()
    #expect(throws: GitHubError.httpStatus(404)) { try #require(results[missing]).get() }
    #expect(throws: ProviderSessionError.wrongAccount) { try #require(results[foreign]).get() }
    #expect(throws: GitHubError.invalidThreadID) { try #require(results[invalid]).get() }
    store.applyMarkReadResults(results, to: firstRegistration)
    #expect(store.unreadSummary().total == 1)
    #expect(store.notification(foreign)?.isUnread == true)

    try #require(await second.perform(.markRead, on: [foreign])[foreign]).get()
    let writes = await fixture.requests.filter { $0.httpMethod == "PATCH" }
    #expect(
        writes.compactMap { $0.url?.path } == [
            "/notifications/threads/11", "/notifications/threads/12", "/notifications/threads/11",
        ])
    #expect(
        writes.compactMap { $0.value(forHTTPHeaderField: "Authorization") } == [
            "Bearer first", "Bearer first", "Bearer second",
        ])
}

@Test func restoredCredentialsMustMatchTheSavedAccountBeforeUse() async throws {
    let fixture = HTTPStub([user(99), user(10), .init(status: 200, body: "[]"), .init(status: 205)])
    let account = NotificationAccount(
        id: AccountID(providerID: GitHubSession.definition.id, stableID: "10"), name: "Saved name")
    let mismatched = try GitHubSession.restore(account, token: "other-account-token", transport: fixture.transport)
    await #expect(throws: ProviderSessionError.authenticationRequired) {
        try await mismatched.sync(validator: nil)
    }
    #expect(await fixture.requests.map { $0.url?.path } == ["/user"])

    let matching = try GitHubSession.restore(account, token: "saved-token", transport: fixture.transport)
    _ = try await matching.sync(validator: nil)
    let id = NotificationID(accountID: account.id, remoteID: "11")
    try #require(await matching.perform(.markRead, on: [id])[id]).get()
    #expect(
        await fixture.requests.map { $0.url?.path } == [
            "/user", "/user", "/notifications", "/notifications/threads/11",
        ])
}

@Test func authenticatedInboxRoutesFilteredReadAndRetryAcrossAccounts() async throws {
    let (workHTTP, personalHTTP) = inboxHTTPFixtures()
    let work = try await GitHubSession.authenticate(token: "work-token", transport: workHTTP.transport)
    let personal = try await GitHubSession.authenticate(token: "personal-token", transport: personalHTTP.transport)
    let coordinator = NotificationCoordinator()
    await coordinator.register(work)
    await coordinator.register(personal)
    try await waitForInbox { await coordinator.overview().unread.total == 3 }

    let initial = await coordinator.snapshot()
    let allMentions = initial.inbox(reason: .mention)
    #expect(allMentions.groups.count == 2)
    let ids = Set(allMentions.groups.flatMap(\.notificationIDs))
    #expect(Set(initial.inbox(reason: .mention, grouping: .timeline).groups.flatMap(\.notificationIDs)) == ids)
    #expect(initial.unreadSummary(in: .account(work.account.id)).total == 2)
    #expect(initial.unreadSummary(in: .account(personal.account.id)).total == 1)
    let workID = NotificationID(accountID: work.account.id, remoteID: "11")
    let personalID = NotificationID(accountID: personal.account.id, remoteID: "11")
    let pullURL = try #require(URL(string: "https://github.com/demo/shared/pull/7"))
    #expect(initial.notification(workID)?.link == .direct(pullURL))

    let writtenAt = Date()
    let outcomes = await coordinator.markRead(ids)
    try #require(outcomes[workID]).get()
    #expect(throws: GitHubError.httpStatus(502)) { try #require(outcomes[personalID]).get() }
    #expect(await coordinator.overview().unread.total == 2)
    try #require(await coordinator.markRead([personalID])[personalID]).get()
    #expect(await coordinator.overview().unread.total == 1)
    #expect(await coordinator.snapshot().inbox(reason: .reviewRequested).groups.first?.unreadCount == 1)
    #expect(await workHTTP.requests.filter { $0.httpMethod == "PATCH" }.count == 1)
    #expect(await personalHTTP.requests.filter { $0.httpMethod == "PATCH" }.count == 2)

    try await waitForInbox {
        await coordinator.overview().accounts.values.allSatisfy { state in
            if case .current(let syncedAt) = state { return syncedAt >= writtenAt }
            return false
        }
    }
    #expect(await coordinator.overview().unread.total == 1)
    #expect(await workHTTP.requests.last?.value(forHTTPHeaderField: "If-Modified-Since") == nil)
    #expect(await personalHTTP.requests.last?.value(forHTTPHeaderField: "If-Modified-Since") == nil)
}

private func inboxHTTPFixtures() -> (HTTPStub, HTTPStub) {
    let shared = item(id: "11", name: "shared", reason: "mention", updated: 55, isPull: true)
    let review = item(id: "12", name: "shared", reason: "review_requested", updated: 51, isPull: true)
    let read = item(id: "11", name: "shared", reason: "mention", updated: 55, isPull: true, unread: false)
    let pollHeader = ["X-Poll-Interval": "2", "Last-Modified": lastModified]
    let workHTTP = HTTPStub([
        user(),
        .init(
            status: 200,
            headers: pollHeader.merging(["Link": "<\(nextPage)>; rel=\"next\""], uniquingKeysWith: { _, new in new }),
            body: "[\(shared)]"),
        .init(status: 200, body: "[\(review)]"), .init(status: 205),
        .init(status: 200, headers: pollHeader, body: "[\(read),\(review)]"),
    ])
    let personalHTTP = HTTPStub([
        user(20, login: "personal"),
        .init(status: 200, headers: pollHeader, body: "[\(shared)]"),
        .init(status: 502), .init(status: 205), .init(status: 200, headers: pollHeader, body: "[\(read)]"),
    ])
    return (workHTTP, personalHTTP)
}

func waitForInbox(_ ready: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(8)
    while !(await ready()) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test func changingReadScopeDiscardsOnlyTheAffectedValidator() async throws {
    let headers = ["X-Poll-Interval": "1", "Last-Modified": lastModified]
    let fixture = HTTPStub([
        user(), .init(status: 200, headers: headers, body: "[]"),
        .init(status: 200, headers: headers, body: "[]"),
    ])
    let session = try await GitHubSession.authenticate(token: "test", transport: fixture.transport)
    let coordinator = NotificationCoordinator()
    var visibility = InboxReadVisibility()
    await coordinator.setReadVisibility(visibility)
    await coordinator.register(session)
    try await waitForInbox {
        if case .current = await coordinator.overview().accounts[session.account.id] { return true }
        return false
    }
    visibility.showReadByAccount[session.account.id] = true
    await coordinator.setReadVisibility(visibility)
    try await waitForInbox { await fixture.requests.count >= 3 }
    await coordinator.removeAccount(session.account.id)
    let requests = await fixture.requests
    #expect(requests[1].url?.query?.contains("all=false") == true)
    #expect(requests[2].url?.query?.contains("all=true") == true)
    #expect(requests[2].value(forHTTPHeaderField: "If-Modified-Since") == nil)
}

private func checkActivity(_ rows: [InboxNotification]) {
    #expect(
        rows.first?.activityMetadata?.attributes == [
            "reason": "team_mention", "subject_type": "PullRequest", "repository": "demo/renamed", "reference": "7",
        ])
    #expect(rows.first?.activityMetadata?.subject == "demo/renamed/pull/7")
}
