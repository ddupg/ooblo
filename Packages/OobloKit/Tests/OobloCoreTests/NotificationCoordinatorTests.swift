import Foundation
import Testing

@testable import OobloCore

private final class TestTimeline: @unchecked Sendable {
    private let lock = NSLock()
    private var offset = Duration.zero

    func advance(by seconds: Int) {
        lock.withLock { offset += .seconds(seconds) }
    }

    private func now() -> Duration {
        lock.withLock { offset }
    }

    var clock: PollingClock {
        PollingClock(
            now: { self.now() },
            wallTime: { Date(timeIntervalSince1970: Double(self.now().components.seconds)) },
            sleepUntil: { deadline in
                while self.now() < deadline {
                    // Only the test waiter uses real time. Deadline eligibility uses the manual timeline.
                    try await Task.sleep(for: .milliseconds(1))
                }
            })
    }
}

private actor ControlledSession: ProviderSession {
    let account: NotificationAccount
    let provider = StubProvider.grouped
    private var responses: [CheckedContinuation<NotificationSyncResult, any Error>] = []
    private var writeResponses: [CheckedContinuation<NotificationActionResults, Never>] = []
    private(set) var validators: [String?] = []
    private(set) var writes: [Set<NotificationID>] = []

    init(_ id: String) {
        account = StubProvider.account(id)
    }

    func sync(validator: String?) async throws -> NotificationSyncResult {
        validators.append(validator)
        return try await withCheckedThrowingContinuation { responses.append($0) }
    }

    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) async -> NotificationActionResults {
        writes.append(ids)
        return await withCheckedContinuation { writeResponses.append($0) }
    }

    func resolveWrite(_ results: NotificationActionResults) throws {
        _ = try #require(writeResponses.first)
        writeResponses.removeFirst().resume(returning: results)
    }

    func resolve(_ result: Result<NotificationSyncResult, any Error>) throws {
        _ = try #require(responses.first)
        responses.removeFirst().resume(with: result)
    }

    nonisolated func snapshot(at seconds: TimeInterval, withNewThread: Bool = false) throws -> NotificationSyncResult {
        var items = [StubProvider.item("shared", account: account, time: seconds)]
        if withNewThread { items.append(StubProvider.item("new", account: account, time: seconds + 1)) }
        return NotificationSyncResult(
            update: .snapshot(try StubProvider.snapshot(account, items)),
            validator: "v\(seconds)", pollInterval: .seconds(10))
    }
}

private func eventually(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while !(await condition()) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(1))
    }
}

@Test func readScopeChangeDuringPollFencesOldSnapshotAndHonorsInterval() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock)
    let session = ControlledSession("A")
    await coordinator.register(session)
    try await eventually { await session.validators.count == 1 }
    await coordinator.setReadVisibility(InboxReadVisibility())
    try await session.resolve(.success(try session.snapshot(at: 1)))
    try await eventually { await coordinator.overview().accounts[session.account.id] == .waiting }
    #expect(await coordinator.overview().unread.total == 0)
    timeline.advance(by: 10)
    try await eventually { await session.validators.count == 2 }
    #expect(await session.validators == [nil, nil])
    try await session.resolve(.success(try session.snapshot(at: 2)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    #expect(await coordinator.overview().mentionSequence == 0)
}

@Test func disconnectCancelsPendingActivityDelivery() async throws {
    let timeline = TestTimeline()
    let (events, continuation) = AsyncStream<String>.makeStream()
    var iterator = events.makeAsyncIterator()
    let coordinator = NotificationCoordinator(clock: timeline.clock) { _, _ in
        continuation.yield("started")
        do {
            try await Task.sleep(for: .seconds(2))
            continuation.yield("delivered")
        } catch {
            continuation.yield("cancelled")
        }
    }
    let session = ControlledSession("A")
    await coordinator.register(session)
    try await eventually { await session.validators.count == 1 }
    try await session.resolve(.success(try session.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    timeline.advance(by: 10)
    try await eventually { await session.validators.count == 2 }
    try await session.resolve(.success(try session.snapshot(at: 2)))
    #expect(await iterator.next() == "started")
    await coordinator.removeAccount(session.account.id)
    #expect(await iterator.next() == "cancelled")
    continuation.finish()
}

@Test func coalescesRefreshAndRespectsPollingAfterWakeAndReconnect() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock, initiallyOnline: false)
    let session = ControlledSession("A")
    await coordinator.register(session)
    await coordinator.refresh()
    await coordinator.didWake()
    #expect(await session.validators.isEmpty)
    #expect(await coordinator.overview().refreshSequence == 0)
    #expect(await coordinator.overview().queuedRefreshes == [session.account.id])

    await coordinator.setOnline(true)
    try await eventually { await session.validators.count == 1 }
    await coordinator.refresh()
    await coordinator.refresh()
    try await session.resolve(.success(try session.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }

    await coordinator.setOnline(false)
    timeline.advance(by: 9)
    await coordinator.didWake()
    await coordinator.setOnline(true)
    await coordinator.refresh()
    #expect(await session.validators.count == 1)

    timeline.advance(by: 1)
    try await eventually { await session.validators.count == 2 }
    #expect(await session.validators == [nil, "v1.0"])
    #expect(await coordinator.overview().refreshSequence == 2)
    #expect(await coordinator.overview().queuedRefreshes.isEmpty)
    try await session.resolve(.success(NotificationSyncResult(update: .unchanged, validator: "v1.0")))
    try await eventually {
        await coordinator.overview().accounts[session.account.id] == .current(Date(timeIntervalSince1970: 10))
    }
    #expect(await coordinator.overview().unread.total == 1)
    #expect(await coordinator.overview().mentionSequence == 0)
    await coordinator.removeAccount(session.account.id)
    timeline.advance(by: 100)
    await coordinator.didWake()
    #expect(await session.validators.count == 2)
}

@Test func retryAndAuthenticationFailuresStayInTheirOwnAccount() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock, maxConcurrentSyncs: 1)
    let first = ControlledSession("A")
    let second = ControlledSession("B")
    await coordinator.register(first)
    await coordinator.register(second)
    try await eventually { await first.validators.count == 1 }
    #expect(await second.validators.isEmpty)
    try await first.resolve(.failure(ProviderSessionError.rateLimited(retryAt: Date(timeIntervalSince1970: 90))))
    try await eventually { await second.validators.count == 1 }
    try await second.resolve(.success(try second.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    #expect(await coordinator.overview().accounts[first.account.id] == .retrying)

    timeline.advance(by: 10)
    try await eventually { await second.validators.count == 2 }
    #expect(await first.validators.count == 1)
    try await second.resolve(.failure(ProviderSessionError.authenticationRequired))
    try await eventually { await coordinator.overview().accounts[second.account.id] == .authenticationRequired }
    timeline.advance(by: 80)
    try await eventually { await first.validators.count == 2 }
    try await first.resolve(.failure(URLError(.timedOut)))
    try await eventually { await coordinator.overview().accounts[first.account.id] == .retrying }
    timeline.advance(by: 60)
    try await eventually { await first.validators.count == 3 }
    #expect(await second.validators.count == 2)
    try await first.resolve(.success(try first.snapshot(at: 2)))
    try await eventually { await coordinator.overview().unread.total == 2 }
}

@Test func removalFencesOldRequestsAndNewUpdatesNotifyOnce() async throws {
    let timeline = TestTimeline()
    let (activity, continuation) = AsyncStream<[InboxNotification]>.makeStream()
    let coordinator = NotificationCoordinator(clock: timeline.clock) { _, items in
        continuation.yield(items)
    }
    var iterator = activity.makeAsyncIterator()
    let old = ControlledSession("A")
    let replacement = ControlledSession("A")
    await coordinator.register(old)
    try await eventually { await old.validators.count == 1 }
    await coordinator.removeAccount(old.account.id)
    await coordinator.register(replacement)
    try await old.resolve(.success(try old.snapshot(at: 200)))
    try await eventually { await replacement.validators.count == 1 }
    #expect(await coordinator.overview().unread.total == 0)
    try await replacement.resolve(.success(try replacement.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    #expect(await coordinator.overview().mentionSequence == 0)

    timeline.advance(by: 10)
    try await eventually { await replacement.validators.count == 2 }
    try await replacement.resolve(.success(try replacement.snapshot(at: 2)))
    try await eventually { await coordinator.overview().mentionSequence == 1 }
    let delivered = await iterator.next()
    #expect(delivered?.map(\.updatedAt) == [Date(timeIntervalSince1970: 2)])

    timeline.advance(by: 10)
    try await eventually { await replacement.validators.count == 3 }
    await coordinator.setOnline(false)
    try await replacement.resolve(.success(try replacement.snapshot(at: 2)))
    try await eventually {
        await coordinator.overview().accounts[replacement.account.id] == .current(Date(timeIntervalSince1970: 20))
    }
    await coordinator.setOnline(true)
    #expect(await coordinator.overview().mentionSequence == 1)
    continuation.finish()
}

@Test func writesWaitForTheirOwnPollAndOnlyApplyConfirmedIDs() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock)
    let first = ControlledSession("A")
    let second = ControlledSession("B")
    let firstID = NotificationID(accountID: first.account.id, remoteID: "shared")
    let secondID = NotificationID(accountID: second.account.id, remoteID: "shared")
    let new = NotificationID(accountID: first.account.id, remoteID: "new")
    await coordinator.register(first)
    await coordinator.register(second)
    try await eventually { await first.validators.count == 1 }
    try await eventually { await second.validators.count == 1 }
    try await first.resolve(.success(try first.snapshot(at: 1)))
    try await second.resolve(.success(try second.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 2 }

    timeline.advance(by: 10)
    try await eventually { await first.validators.count == 2 }
    try await eventually { await second.validators.count == 2 }
    let mark = Task { await coordinator.markRead([firstID, secondID]) }
    try await second.resolve(.success(NotificationSyncResult(update: .unchanged, validator: "v1.0")))
    try await eventually { await second.writes == [[secondID]] }
    #expect(await first.writes.isEmpty)
    try await second.resolveWrite([secondID: .failure(URLError(.timedOut))])

    try await first.resolve(.success(try first.snapshot(at: 1, withNewThread: true)))
    try await eventually { await first.writes == [[firstID]] }
    let repeated = Task { await coordinator.markRead([firstID]) }
    try await first.resolveWrite([firstID: .success(()), new: .success(())])
    try #require(await repeated.value[firstID]).get()
    let results = await mark.value
    try #require(results[firstID]).get()
    #expect(throws: URLError.self) { try #require(results[secondID]).get() }
    #expect(await first.writes.count == 1)
    let snapshot = await coordinator.snapshot()
    #expect(snapshot.notification(firstID)?.isUnread == false)
    #expect(snapshot.notification(secondID)?.isUnread == true)
    #expect(snapshot.notification(new)?.isUnread == true)

    let retry = Task { await coordinator.markRead([secondID]) }
    try await eventually { await second.writes == [[secondID], [secondID]] }
    try await second.resolveWrite([secondID: .success(())])
    try #require(await retry.value[secondID]).get()
    #expect(await coordinator.overview().unread.total == 1)
    timeline.advance(by: 10)
    try await eventually { await first.validators.count == 3 }
    try await eventually { await second.validators.count == 3 }
    #expect(await first.validators.last == .some(nil))
    #expect(await second.validators.last == .some(nil))
    try await first.resolve(.success(try first.snapshot(at: 2, withNewThread: true)))
    try await second.resolve(.success(try second.snapshot(at: 2)))
}

@Test func markingAnotherNotificationReadWaitsForTheAccountsActiveWrite() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock)
    let session = ControlledSession("A")
    let firstID = NotificationID(accountID: session.account.id, remoteID: "shared")
    let secondID = NotificationID(accountID: session.account.id, remoteID: "new")
    await coordinator.register(session)
    try await eventually { await session.validators.count == 1 }
    try await session.resolve(.success(try session.snapshot(at: 1, withNewThread: true)))
    try await eventually { await coordinator.overview().unread.total == 2 }

    let first = Task { await coordinator.markRead([firstID]) }
    try await eventually { await session.writes == [[firstID]] }
    let second = Task { await coordinator.markRead([secondID]) }
    await Task.yield()
    #expect(await session.writes == [[firstID]])
    try await session.resolveWrite([firstID: .success(())])
    try #require(await first.value[firstID]).get()
    try await eventually { await session.writes == [[firstID], [secondID]] }
    try await session.resolveWrite([secondID: .success(())])
    try #require(await second.value[secondID]).get()
    #expect(await coordinator.overview().unread.total == 0)
}

@Test func removingAnAccountInvalidatesAnInflightWrite() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock)
    let old = ControlledSession("A")
    let replacement = ControlledSession("A")
    let id = NotificationID(accountID: old.account.id, remoteID: "shared")
    await coordinator.register(old)
    try await eventually { await old.validators.count == 1 }
    try await old.resolve(.success(try old.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    let mark = Task { await coordinator.markRead([id]) }
    try await eventually { await old.writes == [[id]] }
    await coordinator.removeAccount(old.account.id)
    await coordinator.register(replacement)
    try await old.resolveWrite([id: .success(())])
    let outcome = try #require(await mark.value[id])
    #expect(throws: MarkReadError.accountUnavailable) { try outcome.get() }
    try await eventually { await replacement.validators.count == 1 }
    try await replacement.resolve(.success(try replacement.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    #expect(await coordinator.snapshot().notification(id)?.isUnread == true)
}

@Test func readTargetsCannotClearANewerVersionOrAReconnectedAccount() async throws {
    let timeline = TestTimeline()
    let coordinator = NotificationCoordinator(clock: timeline.clock)
    let session = ControlledSession("A")
    await coordinator.register(session)
    try await eventually { await session.validators.count == 1 }
    try await session.resolve(.success(try session.snapshot(at: 1)))
    try await eventually { await coordinator.overview().unread.total == 1 }
    let id = NotificationID(accountID: session.account.id, remoteID: "shared")
    let target = try #require(await coordinator.snapshot().readTarget(for: id))

    timeline.advance(by: 10)
    try await eventually { await session.validators.count == 2 }
    let queued = Task { await coordinator.markRead([target]) }
    try await session.resolve(.success(try session.snapshot(at: 2)))
    let outcome = try #require(await queued.value[id])
    #expect(throws: MarkReadError.notificationUnavailable) { try outcome.get() }
    #expect(await session.writes.isEmpty)
    #expect(await coordinator.overview().unread.total == 1)

    let latest = try #require(await coordinator.snapshot().readTarget(for: id))
    await coordinator.register(ControlledSession("A"))
    let stale = try #require(await coordinator.markRead([latest])[id])
    #expect(throws: MarkReadError.accountUnavailable) { try stale.get() }
}

@Test func activitySurvivesReconnectAndDoesNotDependOnAlerts() async throws {
    let timeline = TestTimeline()
    let sink = ActivityRecorder()
    let coordinator = NotificationCoordinator(clock: timeline.clock) { _, _ in
        Issue.record("Updated read rows must not generate system alerts")
    }
    await coordinator.setActivitySink(sink)
    let accounts = [ControlledSession("A"), ControlledSession("B")]
    for session in accounts { await coordinator.register(session) }
    for round in 1...3 {
        if round == 2 { await coordinator.setOnline(false) }
        timeline.advance(by: 10)
        await coordinator.setOnline(true)
        for session in accounts {
            try await eventually { await session.validators.count == round }
            let item = StubProvider.item("same", account: session.account, time: Double(round), unread: false)
            let snapshot = try StubProvider.snapshot(session.account, [item])
            try await session.resolve(
                .success(NotificationSyncResult(update: .snapshot(snapshot), pollInterval: .seconds(10))))
            try await eventually {
                await coordinator.overview().accounts[session.account.id] == .current(timeline.clock.wallTime())
            }
        }
    }
    await coordinator.removeAccount(accounts[0].account.id)
    #expect(sink.cancellations == [accounts[0].account.id])
    #expect(sink.events.map(\.account.name) == ["A", "B", "A", "B"])
    #expect(Set(sink.events.map(\.id)).count == 4)
    #expect(sink.events.map(\.notification.updatedAt.timeIntervalSince1970) == [2, 2, 3, 3])
}
