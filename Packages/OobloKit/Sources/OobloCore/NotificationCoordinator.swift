import Foundation

public enum AccountSyncState: Equatable, Sendable {
    case waiting
    case syncing
    case current(Date)
    case retrying
    case authenticationRequired
}

public struct SyncOverview: Sendable {
    public let unread: UnreadSummary
    public let isOnline: Bool
    public let accounts: [AccountID: AccountSyncState]
    /// Advances when an applied snapshot contains a new unread mention.
    public let mentionSequence: UInt64
}

/// Owns the live store and schedules all accounts on one monotonic timer.
public actor NotificationCoordinator {
    public typealias ActivityHandler = @Sendable (NotificationAccount, [InboxNotification]) -> Void

    private struct Connection {
        let session: any ProviderSession
        let registration: NotificationStore.Registration
        var validator: String?
        var interval = Duration.seconds(60)
        var nextPoll: Duration
        var state: AccountSyncState = .waiting
        var failures = 0
        var watermark: ActivityWatermark?
    }

    private struct Timer {
        let deadline: Duration
        let task: Task<Void, Never>
    }

    private let clock: PollingClock
    private let maxConcurrentSyncs: Int
    private let onActivity: ActivityHandler
    private var isOnline: Bool
    private var store = NotificationStore()
    private var connections: [AccountID: Connection] = [:]
    private var activeSyncs: [NotificationStore.Registration: Task<Void, Never>] = [:]
    private var manualRefresh: Set<AccountID> = []
    private var timer: Timer?
    private var subscribers: [UUID: AsyncStream<Void>.Continuation] = [:]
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
        self.onActivity = onActivity
    }

    deinit {
        timer?.task.cancel()
        for sync in activeSyncs.values { sync.cancel() }
        for subscriber in subscribers.values { subscriber.finish() }
    }

    public func register(_ session: any ProviderSession) {
        let id = session.account.id
        let previous = connections[id]
        if let previous { activeSyncs[previous.registration]?.cancel() }
        let registration = store.register(session.account, provider: session.provider)
        var connection = Connection(session: session, registration: registration, nextPoll: clock.now())
        connection.watermark = previous?.watermark
        connection.interval = previous?.interval ?? connection.interval
        // A credential replacement retains the account's known polling floor.
        connection.nextPoll = max(previous?.nextPoll ?? connection.nextPoll, connection.nextPoll)
        connections[id] = connection
        pump()
        publish()
    }

    public func removeAccount(_ id: AccountID) {
        guard let connection = connections.removeValue(forKey: id) else { return }
        activeSyncs[connection.registration]?.cancel()
        manualRefresh.remove(id)
        store.removeAccount(id)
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
        for account in store.storedAccounts(in: scope) {
            let id = account.account.id
            guard connections[id]?.state != .authenticationRequired,
                activeSyncs[account.registration] == nil
            else { continue }
            manualRefresh.insert(id)
        }
        pump()
    }

    public func overview() -> SyncOverview {
        SyncOverview(
            unread: store.unreadSummary(), isOnline: isOnline,
            accounts: connections.mapValues(\.state), mentionSequence: mentionSequence)
    }

    public func snapshot() -> NotificationStore {
        store
    }

    /// A coalescing stream of invalidations. Observers pull summaries or snapshots as needed.
    public func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        subscribers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeSubscriber(id) }
        }
        continuation.yield()
        return stream
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    private func publish() {
        for subscriber in subscribers.values { subscriber.yield() }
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
        manualRefresh.remove(registration.accountID)
        connections[registration.accountID]?.state = .syncing
        connections[registration.accountID]?.nextPoll = now + connection.interval
        activeSyncs[registration] = Task { [weak self] in
            let result: Result<NotificationSyncResult, any Error>
            do {
                result = .success(try await connection.session.sync(validator: connection.validator))
            } catch {
                result = .failure(error)
            }
            await self?.finishSync(registration, result: result)
        }
        publish()
    }

    private func finishSync(
        _ registration: NotificationStore.Registration, result: Result<NotificationSyncResult, any Error>
    ) {
        activeSyncs.removeValue(forKey: registration)
        defer { pump() }
        guard var connection = connections[registration.accountID], connection.registration == registration else {
            return
        }

        let previous = store.snapshot(for: registration.accountID)
        var activity: [InboxNotification] = []
        switch result {
        case .success(let update) where store.apply(update, to: registration):
            if let interval = update.pollInterval, interval > .zero {
                connection.interval = interval
            }
            connection.nextPoll = clock.now() + connection.interval
            connection.validator = update.validator
            connection.failures = 0
            connection.state = .current(clock.wallTime())
            if case .snapshot(let snapshot) = update.update {
                var watermark = connection.watermark ?? ActivityWatermark()
                activity = watermark.advance(with: snapshot, previous: previous)
                connection.watermark = watermark
            }
        case .failure(ProviderSessionError.authenticationRequired):
            connection.state = .authenticationRequired
            manualRefresh.remove(registration.accountID)
        case .failure(ProviderSessionError.rateLimited(let retryAt)):
            let seconds = max(retryAt?.timeIntervalSince(clock.wallTime()) ?? 60, 0)
            connection.nextPoll = clock.now() + max(connection.interval, .seconds(seconds))
            connection.state = .retrying
        default:
            connection.failures = min(connection.failures + 1, 6)
            let backoff = Duration.seconds(min(15 * (1 << (connection.failures - 1)), 300))
            connection.nextPoll = clock.now() + max(connection.interval, backoff)
            connection.state = .retrying
        }
        connections[registration.accountID] = connection
        if activity.contains(where: { $0.reason == .mention }) {
            mentionSequence &+= 1
        }
        publish()
        if !activity.isEmpty { onActivity(connection.session.account, activity) }
    }
}
