import Foundation
import OobloCore
import Testing

@testable import OobloGitHub

@Test func repositoryAndAccountReadsUseOneRequestAndAcceptedWaitsForSync() async throws {
    let old = item(id: "11", name: "shared", reason: "mention", updated: 51, isPull: true)
    let read = item(id: "11", name: "shared", reason: "mention", updated: 51, isPull: true, unread: false)
    let later = item(id: "12", name: "shared", reason: "review_requested", updated: 57, isPull: true)
    let other = item(id: "13", name: "other", reason: "subscribed", updated: 53, isPull: true, repositoryID: 43)
    let poll = ["X-Poll-Interval": "1", "Last-Modified": "Fri, 02 Jan 2026 03:04:59 GMT"]
    let before = HTTPStub.Reply(status: 200, headers: poll, body: "[\(old),\(later),\(other)]")
    let after = HTTPStub.Reply(status: 200, headers: poll, body: "[\(read),\(later),\(other)]")
    let fixture = HTTPStub([user(), before, .init(status: 202), before, after, .init(status: 205)])
    let session = try await GitHubSession.authenticate(token: "test-token", transport: fixture.transport)
    let coordinator = NotificationCoordinator()
    let account = session.account.id
    await coordinator.register(session)
    try await waitForInbox { await coordinator.overview().unread.total == 3 }
    let store = await coordinator.snapshot()
    let group = try #require(store.inbox().groups.first { $0.descriptor?.id == "42" })
    let repository = try #require(store.scopedReadTarget(for: group.id))
    let cutoff = try Date("2026-01-02T03:04:55Z", strategy: .iso8601)

    guard case .awaitingSync = try await coordinator.markRead(repository, through: cutoff) else {
        Issue.record("Expected GitHub to accept the repository write for background processing")
        return
    }
    #expect(await coordinator.overview().unread.total == 3)
    try await waitForInbox { await fixture.requests.count >= 4 }
    #expect(await coordinator.overview().accountsAwaitingReadSync == [account])
    #expect(await coordinator.overview().unread.total == 3)
    try await waitForInbox { await coordinator.overview().accountsAwaitingReadSync.isEmpty }
    #expect(await coordinator.overview().unread.total == 2)

    let accountGroup = try #require(store.inbox(grouping: .account).groups.first)
    let accountScope = try #require(store.scopedReadTarget(for: accountGroup.id))
    #expect(accountScope.scope == .account(account))
    guard case .completed = try await coordinator.markRead(accountScope, through: cutoff) else {
        Issue.record("Expected GitHub to complete the account write")
        return
    }
    let final = await coordinator.snapshot()
    #expect(final.unreadSummary().total == 1)
    #expect(final.notification(NotificationID(accountID: account, remoteID: "12"))?.isUnread == true)
    await coordinator.removeAccount(account)

    try expectScopedReadRequests(await fixture.requests)
}

private func expectScopedReadRequests(_ requests: [URLRequest]) throws {
    let writes = requests.filter { $0.httpMethod != "GET" }
    #expect(writes.map(\.httpMethod) == ["PUT", "PUT"])
    #expect(writes.compactMap { $0.url?.path } == ["/repos/demo/shared/notifications", "/notifications"])
    #expect(writes.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer test-token" })
    try #require(requests.count >= 5)
    #expect(requests[3...4].allSatisfy { $0.value(forHTTPHeaderField: "If-Modified-Since") == nil })
    let repositoryBody = try #require(writes.first?.httpBody)
    #expect(
        try JSONDecoder().decode([String: String].self, from: repositoryBody) == [
            "last_read_at": "2026-01-02T03:04:55Z"
        ])
    let accountBody = try #require(writes.last?.httpBody)
    let accountPayload = try #require(JSONSerialization.jsonObject(with: accountBody) as? [String: Any])
    #expect(accountPayload["read"] as? Bool == true)
    #expect(accountPayload["last_read_at"] as? String == "2026-01-02T03:04:55Z")
}
