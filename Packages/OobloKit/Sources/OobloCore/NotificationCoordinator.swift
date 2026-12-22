import Foundation

/// Owns the live store and schedules all accounts on one monotonic timer.
public actor NotificationCoordinator {
    public typealias ActivityHandler = @Sendable (NotificationAccount, [InboxNotification]) async -> Void

    private typealias ReadJob = Task<NotificationActionResults, Never>

    private struct Timer {
        let deadline: Duration
        let task: Task<Void, Never>
    }

    private let clock: PollingClock
    private let maxConcurrentSyncs: Int
    private var activitySink: (any ActivitySink)?
    private var deliveries: ActivityDelivery
    private var isOnline: Bool
    private var store = NotificationStore()
    private var connections: [AccountID: Connection] = [:]
    private var activeSyncs: [NotificationStore.Registration: Task<Void, Never>] = [:]
    private var activeWrites: [NotificationStore.Registration: (targets: Set<ReadTarget>, task: ReadJob)] = [:]
    private var refreshSequence: UInt64 = 0
    private var manualRefresh: Set<AccountID> = []
    private var timer: Timer?
    private var visibility: InboxReadVisibility?
    var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var mentionSequence: UInt64 = 0

    public init(initiallyOnline: Bool = true, onActivity: @escaping ActivityHandler = { _, _ in }) {
        self.init(clock: .continuous, initiallyOnline: initiallyOnline, onActivity: onActivity)
    }

    init(
        clock: PollingClock,
        initiallyOnline: Bool = true,
        maxConcurrentSyncs: Int = 2,
        onActivity: @escaping ActivityHandler = { _, _ in }
    ) {
        precondition(maxConcurrentSyncs > 0)
        self.clock = clock
        self.isOnline = initiallyOnline
        self.maxConcurrentSyncs = maxConcurrentSyncs
        self.deliveries = ActivityDelivery(handler: onActivity)
    }

    deinit {
        timer?.task.cancel()
        deliveries.cancelAll()
        for sync in activeSyncs.values { sync.cancel() }
        for write in activeWrites.values { write.task.cancel() }
        for subscriber in subscribers.values { subscriber.finish() }
    }

    public func setActivitySink(_ sink: (any ActivitySink)?) {
        activitySink = sink
    }

    public func register(_ session: any ProviderSession) {
        let id = session.account.id
        let previous = connections[id]
        if let previous {
            deliveries.cancel(id)
            activeSyncs[previous.registration]?.cancel()
            activeWrites[previous.registration]?.task.cancel()
        }
        let registration = store.register(session.account, provider: session.provider)
        var connection = Connection(session: session, registration: registration, nextPoll: clock.now())
        connection.includingRead = includesRead(session)
        connection.watermark = previous?.watermark
        connection.resumeRequestsAfter = previous?.resumeRequestsAfter
        connection.interval = previous?.interval ?? connection.interval
        // A credential replacement retains the account's known polling floor.
        connection.nextPoll = max(previous?.nextPoll ?? connection.nextPoll, connection.nextPoll)
        connections[id] = connection
        pump()
        publish()
    }

    public func removeAccount(_ id: AccountID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        deliveries.cancel(id)
        activeSyncs[connection.registration]?.cancel()
        activeWrites[connection.registration]?.task.cancel()
        manualRefresh.remove(id)
        activitySink?.cancel(for: id)
        store.removeAccount(id)
        pump()
        publish()
    }

    private func includesRead(_ session: any ProviderSession) -> Bool {
        !session.provider.supportsReadStatus || (visibility?.showsRead(for: session.account.id) ?? true)
    }

    public func setReadVisibility(_ value: InboxReadVisibility) {
        visibility = value
        for (id, var connection) in connections {
            let include = includesRead(connection.session)
            guard include != connection.includingRead else { continue }
            connection.includingRead = include
            connection.validator = nil
            if case .current = connection.state { connection.state = .waiting }
            connections[id] = connection
        }
        pump()
        publish()
    }

    public func setOnline(_ value: Bool) {
        guard isOnline != value else { return }
        isOnline = value
        pump()
        publish()
    }

    public func didWake() {
        pump()
    }

    /// Queue an explicit refresh, respecting the account's polling and retry deadlines.
    public func refresh(_ scope: InboxScope = .all) {
        let previous = manualRefresh
        for account in store.storedAccounts(in: scope) {
            let id = account.account.id
            guard connections[id]?.state != .authenticationRequired,
                activeSyncs[account.registration] == nil
            else { continue }
            manualRefresh.insert(id)
        }
        pump()
        if previous != manualRefresh { publish() }
    }

    public func overview() -> SyncOverview {
        SyncOverview(
            unread: store.unreadSummary(), isOnline: isOnline,
            accounts: connections.mapValues(\.state), mentionSequence: mentionSequence, queuedRefreshes: manualRefresh,
            refreshSequence: refreshSequence)
    }

    public func snapshot() -> NotificationStore { store }

    public func inboxSnapshot() -> (store: NotificationStore, sync: SyncOverview) {
        (store, overview())
    }

    private func pump() {
        let capacity = maxConcurrentSyncs - activeSyncs.count
        guard isOnline, capacity > 0 else {
            schedule(nil)
            return
        }

        let candidates = connections.values.filter { connection in
            connection.state != .authenticationRequired
                && !activeSyncs.keys.contains { $0.accountID == connection.registration.accountID }
                && !activeWrites.keys.contains { $0.accountID == connection.registration.accountID }
        }.sorted { lhs, rhs in
            if lhs.nextPoll != rhs.nextPoll { return lhs.nextPoll < rhs.nextPoll }
            let lhsManual = manualRefresh.contains(lhs.registration.accountID)
            let rhsManual = manualRefresh.contains(rhs.registration.accountID)
            if lhsManual != rhsManual { return lhsManual }
            return lhs.registration.accountID.stableID < rhs.registration.accountID.stableID
        }
        let now = clock.now()
        var started = 0
        for connection in candidates {
            if connection.nextPoll > now {
                schedule(connection.nextPoll)
                return
            }
            startSync(connection, at: now)
            started += 1
            if started == capacity { break }
        }
        schedule(nil)
    }

    private func schedule(_ deadline: Duration?) {
        guard timer?.deadline != deadline else { return }
        timer?.task.cancel()
        timer = deadline.map { deadline in
            let task = Task { [clock, weak self] in
                do {
                    try await clock.sleepUntil(deadline)
                    try Task.checkCancellation()
                    await self?.timerFired()
                } catch {
                    return
                }
            }
            return Timer(deadline: deadline, task: task)
        }
    }

    private func timerFired() {
        guard !Task.isCancelled else { return }
        timer = nil
        pump()
    }

    private func startSync(_ connection: Connection, at now: Duration) {
        let registration = connection.registration
        if manualRefresh.remove(registration.accountID) != nil { refreshSequence &+= 1 }
        connections[registration.accountID]?.state = .syncing
        connections[registration.accountID]?.nextPoll = now + connection.interval
        activeSyncs[registration] = Task { [weak self] in
            let result: Result<NotificationSyncResult, any Error>
            do {
                result = .success(
                    try await connection.session.sync(
                        validator: connection.validator, includingRead: connection.includingRead))
            } catch {
                result = .failure(error)
            }
            await self?.finishSync(registration, includingRead: connection.includingRead, result: result)
        }
        publish()
    }

    private func finishSync(
        _ registration: NotificationStore.Registration, includingRead: Bool,
        result: Result<NotificationSyncResult, any Error>
    ) {
        activeSyncs.removeValue(forKey: registration)
        defer { pump() }
        guard var connection = connections[registration.accountID], connection.registration == registration else {
            return
        }

        let previous = store.snapshot(for: registration.accountID)
        var activity: [InboxNotification] = []
        switch result {
        case .success(let update) where includingRead != connection.includingRead:
            connection.scheduleNextPoll(update, clock: clock)
            connection.state = .waiting
        case .success(let update) where store.apply(update, to: registration):
            connection.scheduleNextPoll(update, clock: clock)
            connection.validator = update.validator
            connection.failures = 0
            connection.state = .current(clock.wallTime())
            if case .snapshot(let snapshot) = update.update {
                var watermark = connection.watermark ?? ActivityWatermark()
                activity = watermark.advance(
                    with: snapshot, previous: previous,
                    includingRead: includingRead)
                connection.watermark = watermark
            }
        case .failure(let error) where connection.recordFailure(error, clock: clock):
            manualRefresh.remove(registration.accountID)
            connection.nextPoll = max(connection.nextPoll, clock.now() + connection.interval)
        default:
            connection.failures = min(connection.failures + 1, 6)
            let backoff = Duration.seconds(min(15 * (1 << (connection.failures - 1)), 300))
            connection.nextPoll = clock.now() + max(connection.interval, backoff)
            connection.state = .retrying
        }
        // A link request can finish while the poll is in flight.
        let oldState = connections[registration.accountID]?.state
        if oldState == .authenticationRequired || connection.state == .authenticationRequired {
            connection.state = .authenticationRequired
        } else if let resume = connection.resumeRequestsAfter, resume > clock.now() {
            connection.state = .retrying
            connection.nextPoll = max(connection.nextPoll, resume)
        }
        connections[registration.accountID] = connection
        activity = connection.alerts(afterForwarding: activity, to: activitySink)
        if activity.contains(where: { $0.isUnread && $0.reason == .mention }) {
            mentionSequence &+= 1
        }
        publish()
        if !activity.isEmpty { deliveries.enqueue(connection.session.account, activity) }
    }
}
extension NotificationCoordinator {
    public func resolveLink(for id: NotificationID) async throws -> URL {
        guard let link = store.notification(id)?.link else { throw NotificationLinkError.unavailable }
        switch link {
        case .direct(let url), .inbox(let url):
            return url
        case .deferred(let endpoint):
            guard let connection = connections[id.accountID] else { throw NotificationLinkError.unavailable }
            guard isOnline else { throw NotificationLinkError.offline }
            if let error = connection.requestError(at: clock.now()) { throw error }
            let url: URL
            do {
                url = try await connection.session.resolveLink(endpoint, for: id)
            } catch {
                guard var current = connections[id.accountID], current.registration == connection.registration,
                    current.recordFailure(error, clock: clock)
                else { throw error }
                connections[id.accountID] = current
                pump()
                publish()
                throw error
            }
            try Task.checkCancellation()
            guard connections[id.accountID]?.registration == connection.registration,
                store.notification(id)?.link == link
            else { throw NotificationLinkError.unavailable }
            return url
        }
    }

    public func markRead(_ targets: Set<ReadTarget>) async -> NotificationActionResults {
        var results: NotificationActionResults = [:]
        var jobs: [(Set<ReadTarget>, ReadJob)] = []
        for (registration, items) in Dictionary(grouping: targets, by: \.registration) {
            guard connections[registration.accountID]?.registration == registration else {
                for item in items { results[item.id] = .failure(MarkReadError.accountUnavailable) }
                continue
            }
            let pending = Set(items)
            jobs.append((pending, queueMarkRead(pending, registration: registration)))
        }
        pump()
        for (pending, job) in jobs {
            let outcomes = await job.value
            for target in pending {
                results[target.id] = outcomes[target.id] ?? .failure(MarkReadError.accountUnavailable)
            }
        }
        return results
    }

    private func queueMarkRead(_ targets: Set<ReadTarget>, registration: NotificationStore.Registration) -> ReadJob {
        if let existing = activeWrites[registration], targets.isSubset(of: existing.targets) { return existing.task }
        if let previous = activeWrites.first(where: { $0.key.accountID == registration.accountID })?.value.task {
            return Task { [self] in
                _ = await previous.value
                guard connections[registration.accountID]?.registration == registration, !Task.isCancelled
                else { return [:] }
                return await markRead(targets)
            }
        }
        let precedingSync = activeSyncs[registration]
        let task = Task { [weak self] in
            await precedingSync?.value
            return await self?.performMarkRead(targets, registration: registration) ?? [:]
        }
        activeWrites[registration] = (targets, task)
        return task
    }

    private func performMarkRead(
        _ targets: Set<ReadTarget>, registration: NotificationStore.Registration
    ) async -> NotificationActionResults {
        defer {
            activeWrites.removeValue(forKey: registration)
            pump()
        }
        let ids = Set(targets.map(\.id))
        let accountID = registration.accountID
        guard let connection = connections[accountID], connection.registration == registration, !Task.isCancelled else {
            return failures(for: ids, with: MarkReadError.accountUnavailable)
        }
        guard isOnline else { return failures(for: ids, with: MarkReadError.offline) }
        if let error = connection.requestError(at: clock.now()) {
            return failures(for: ids, with: error)
        }

        // A poll or another write can change the thread while this job waits.
        let pending = targets.filter { store.readTarget(for: $0.id) == $0 }.map(\.id)
        let skipped = Dictionary(
            uniqueKeysWithValues: ids.subtracting(pending).map {
                ($0, store.unavailableReadResult(for: $0))
            })
        guard !pending.isEmpty else { return skipped }
        let response = await connection.session.perform(.markRead, on: Set(pending))
        guard var current = connections[accountID], current.registration == registration, !Task.isCancelled else {
            return failures(for: ids, with: MarkReadError.accountUnavailable)
        }
        let results = Dictionary(
            uniqueKeysWithValues: pending.map {
                ($0, response[$0] ?? .failure(MarkReadError.notificationUnavailable))
            })
        for outcome in results.values {
            if case .failure(let error) = outcome { current.recordFailure(error, clock: clock) }
        }
        // Reconcile with GitHub after both successes and uncertain transport failures.
        current.validator = nil
        store.applyMarkReadResults(results, to: registration)
        connections[accountID] = current
        publish()
        return results.merging(skipped) { first, _ in first }
    }

    private func failures(
        for ids: some Sequence<NotificationID>, with error: any Error
    ) -> NotificationActionResults {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, .failure(error)) })
    }
}
