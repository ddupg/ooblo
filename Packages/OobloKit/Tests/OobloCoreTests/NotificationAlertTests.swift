import Foundation
import OobloCore
import Testing

@Test func singleAlertResolvesOnlyItsOwnAccountAndVersion() async throws {
    let coordinator = NotificationCoordinator()
    let account = StubProvider.account("42")
    let item = StubProvider.item("7", account: account, time: 12.875)
    let alert = try #require(NotificationAlert(accountID: account.id, activity: [item]))
    let data = try JSONEncoder().encode(alert)
    #expect(try JSONDecoder().decode(NotificationAlert.self, from: data) == alert)
    let payload = try #require(String(data: data, encoding: .utf8))
    #expect(!payload.contains("https"))
    await coordinator.register(try StubProvider.session(account, [item]))
    let destination = await coordinator.destination(for: alert)
    let target = try #require(await coordinator.snapshot().readTarget(for: item.id))
    #expect(destination == .open(try #require(URL(string: "https://example.com/pull/1")), target))
    let old = StubProvider.item("7", account: account, time: 4)
    let stale = try #require(NotificationAlert(accountID: account.id, activity: [old]))
    #expect(await coordinator.destination(for: stale) == .unavailable(account.id))

    let other = StubProvider.account("42", provider: StubProvider.ungrouped)
    let foreign = StubProvider.item("7", account: other)
    #expect(NotificationAlert(accountID: account.id, activity: [item, foreign]) == nil)
    await coordinator.register(try StubProvider.session(other, [foreign], provider: StubProvider.ungrouped))
    await coordinator.removeAccount(account.id)
    #expect(await coordinator.destination(for: alert) == .unavailable(nil))
}

@Test func providerWithoutReadStateCanOpenAnAlertAndSummariesStayLocal() async throws {
    let feed = ProviderDefinition(id: ProviderID("feed"), name: "Feed")
    let account = StubProvider.account("42", provider: feed)
    let url = try #require(URL(string: "https://example.invalid/entries/1"))
    let item = InboxNotification(
        id: NotificationID(accountID: account.id, remoteID: "7"), title: "New entry",
        link: .direct(url), updatedAt: .now, reason: .other("event"), isUnread: false)
    let missing = InboxNotification(
        id: NotificationID(accountID: account.id, remoteID: "8"), title: "No link",
        updatedAt: .now, reason: .other("event"), isUnread: false)
    let coordinator = NotificationCoordinator()
    await coordinator.register(try StubProvider.session(account, [item, missing], provider: feed))
    let single = try #require(NotificationAlert(accountID: account.id, activity: [item]))
    #expect(await coordinator.destination(for: single) == .open(url, nil))
    let summary = try #require(NotificationAlert(accountID: account.id, activity: [item, missing]))
    #expect(await coordinator.destination(for: summary) == .inbox(account.id))
    let absent = try #require(NotificationAlert(accountID: account.id, activity: [missing]))
    #expect(await coordinator.destination(for: absent) == .unavailable(account.id))
}

@Test func providerInboxFallbackNeverMarksAnItemRead() async throws {
    let account = StubProvider.account("42")
    let url = try #require(URL(string: "https://example.invalid/inbox"))
    let item = InboxNotification(
        id: NotificationID(accountID: account.id, remoteID: "7"), title: "New entry",
        link: .inbox(url), updatedAt: .now, reason: .mention, isUnread: true, actions: [.markRead])
    let coordinator = NotificationCoordinator()
    await coordinator.register(try StubProvider.session(account, [item]))
    let alert = try #require(NotificationAlert(accountID: account.id, activity: [item]))
    #expect(await coordinator.destination(for: alert) == .open(url, nil))
}

@Test func coldAlertWaitsForConnectivityAndUsesTheFirstSnapshot() async throws {
    let coordinator = NotificationCoordinator(initiallyOnline: false)
    let account = StubProvider.account("42")
    let item = StubProvider.item("7", account: account)
    await coordinator.register(try StubProvider.session(account, [item]))
    let alert = try #require(NotificationAlert(accountID: account.id, activity: [item]))
    let response = Task { await coordinator.destination(for: alert) }
    await coordinator.setOnline(true)
    guard case .open(_, let target) = await response.value else {
        Issue.record("Expected the current notification to open after the initial sync")
        return
    }
    #expect(target?.id == item.id)
}

@Test func aFailedDeferredDestinationReturnsToTheSourceInbox() async throws {
    let coordinator = NotificationCoordinator()
    let account = StubProvider.account("42")
    let item = InboxNotification(
        id: NotificationID(accountID: account.id, remoteID: "release"), title: "Release",
        link: .deferred(try #require(URL(string: "https://example.invalid/lookup"))),
        updatedAt: .now, reason: .other("release"), isUnread: true, actions: [.markRead])
    let session = try StubProvider.session(account, [item])
    await coordinator.register(session)
    let alert = try #require(NotificationAlert(accountID: account.id, activity: [item]))
    #expect(await coordinator.destination(for: alert) == .unavailable(account.id))
    #expect(await session.operationCalls == 0)
}
