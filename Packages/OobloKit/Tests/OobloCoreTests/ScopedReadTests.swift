import Foundation
import Testing

@testable import OobloCore

private actor EnumeratingSession: ProviderSession {
    let account: NotificationAccount
    let provider = ProviderDefinition(
        id: StubProvider.grouped.id, name: "Grouped", supportsReadStatus: true, supportsAccountMarkRead: true)
    let cached: NotificationID
    let uncached: NotificationID
    private(set) var writes: [Set<NotificationID>] = []

    init(foreign: Bool) {
        let account = StubProvider.account("A")
        self.account = account
        cached = NotificationID(accountID: account.id, remoteID: "shared")
        uncached = NotificationID(accountID: foreign ? StubProvider.account("B").id : account.id, remoteID: "uncached")
    }

    func sync(validator: String?) throws -> NotificationSyncResult {
        let snapshot = try StubProvider.snapshot(
            account, [StubProvider.item(cached.remoteID, account: account, time: 1)])
        return NotificationSyncResult(update: .snapshot(snapshot))
    }

    func markRead(in scope: MarkReadScope, through cutoff: Date, group: GroupDescriptor?) -> ScopedMarkReadResult {
        .enumerated([cached, uncached])
    }

    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) -> NotificationActionResults {
        writes.append(ids)
        return [cached: .success(()), uncached: .failure(URLError(.timedOut))]
    }
}

@Test(arguments: [false, true]) func scopedReadUsesOnlyCompleteAccountLocalEnumeration(foreign: Bool) async throws {
    let session = EnumeratingSession(foreign: foreign)
    let coordinator = NotificationCoordinator()
    await coordinator.register(session)
    let target = try #require(await coordinator.snapshot().scopedReadTarget(for: .account(session.account.id)))
    let cutoff = Date(timeIntervalSince1970: 2)
    if foreign {
        await #expect(throws: ProviderSessionError.wrongAccount) {
            try await coordinator.markRead(target, through: cutoff)
        }
        #expect(await session.writes.isEmpty)
        #expect(await coordinator.overview().unread.total == 1)
    } else {
        guard case .notifications(let results) = try await coordinator.markRead(target, through: cutoff) else {
            Issue.record("Expected ID outcomes")
            return
        }
        try #require(results[session.cached]).get()
        #expect(throws: URLError.self) { try #require(results[session.uncached]).get() }
        #expect(await session.writes == [[session.cached, session.uncached]])
        #expect(await coordinator.overview().unread.total == 0)
    }
}

@Test func scopedReadRejectsAReconnectedAccountBeforeWriting() async throws {
    let session = EnumeratingSession(foreign: false)
    let replacement = EnumeratingSession(foreign: false)
    let coordinator = NotificationCoordinator()
    await coordinator.register(session)
    let target = try #require(await coordinator.snapshot().scopedReadTarget(for: .account(session.account.id)))
    await coordinator.register(replacement)
    await #expect(throws: MarkReadError.accountUnavailable) {
        try await coordinator.markRead(target, through: Date())
    }
    #expect(await session.writes.isEmpty)
    #expect(await replacement.writes.isEmpty)
}
