import Foundation

public struct DeliveryRecord: Identifiable, Sendable {
    public let id = UUID()
    public let ruleID: String
    public let eventID: UUID
    public let time = Date()
    public let attempts: Int
    public let result: Result

    public enum Result: Equatable, Sendable {
        case accepted(Int)
        case rejected(Int)
        case unavailable, credential, overflow
    }
}

/// All mutable state is protected by the lock. Only the bounded worker tasks perform I/O.
public final class WebhookDelivery: ActivitySink, @unchecked Sendable {
    public typealias Send = @Sendable (String, Data) async throws -> WebhookResponse
    typealias Sleep = @Sendable (Double) async throws -> Void

    private struct Job: Sendable {
        let activity: NotificationActivity
        let rule: IntegrationRule

        func record(_ result: DeliveryRecord.Result, attempts: Int) -> DeliveryRecord {
            DeliveryRecord(ruleID: rule.id, eventID: activity.id, attempts: attempts, result: result)
        }
    }

    private struct Worker {
        let job: Job
        let task: Task<Void, Never>
    }

    private let lock = NSLock()
    private let send: Send
    private let sleep: Sleep
    private let capacity: Int
    private let concurrency: Int
    private var router = IntegrationRouter(rules: [], providers: [])
    private var pending: [Job] = []
    private var running: [String: Worker] = [:]
    private var history: [DeliveryRecord] = []
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]

    public convenience init(send: @escaping Send) {
        self.init(capacity: 128, concurrency: 4, send: send, sleep: { try await Task.sleep(for: .seconds($0)) })
    }

    init(capacity: Int, concurrency: Int, send: @escaping Send, sleep: @escaping Sleep) {
        self.capacity = capacity
        self.concurrency = concurrency
        self.send = send
        self.sleep = sleep
    }

    deinit {
        for worker in running.values { worker.task.cancel() }
        for listener in listeners.values { listener.finish() }
    }

    public func configure(rules: [IntegrationRule], providers: [ProviderDefinition]) {
        let next = IntegrationRouter(rules: rules, providers: providers)
        lock.withLock {
            router = next
            cancelJobs { job in !next.destinations(for: job.activity).contains(job.rule) }
        }
    }

    public func receive(_ activity: NotificationActivity) {
        lock.withLock {
            for rule in router.destinations(for: activity) {
                let job = Job(activity: activity, rule: rule)
                if running.count + pending.count >= capacity {
                    append(job.record(.overflow, attempts: 0))
                } else {
                    pending.append(job)
                }
            }
            pump()
        }
    }

    public func cancel(for account: AccountID) {
        lock.withLock { cancelJobs { $0.activity.account.id == account } }
    }

    private func cancelJobs(where matches: (Job) -> Bool) {
        pending.removeAll(where: matches)
        for worker in running.values where matches(worker.job) { worker.task.cancel() }
    }

    public var records: [DeliveryRecord] { lock.withLock { history } }
    var outstanding: Int { lock.withLock { pending.count + running.count } }

    public func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, listener) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        listener.onTermination = { [weak self] _ in self?.removeListener(id) }
        lock.withLock { listeners[id] = listener }
        listener.yield()
        return stream
    }

    private func removeListener(_ id: UUID) {
        lock.withLock { listeners[id] = nil }
    }

    private func append(_ record: DeliveryRecord) {
        if history.count == 64 { history.removeFirst() }
        history.append(record)
        for listener in listeners.values { listener.yield() }
    }

    // Preserve order within a rule while allowing unrelated destinations to proceed.
    private func pump() {
        while running.count < concurrency, let index = pending.firstIndex(where: { running[$0.rule.id] == nil }) {
            let job = pending.remove(at: index)
            let task = Task.detached { [weak self, send, sleep] in
                let record = await Self.deliver(job, send: send, sleep: sleep)
                self?.finish(job.rule.id, record: record)
            }
            running[job.rule.id] = Worker(job: job, task: task)
        }
    }

    private func finish(_ id: String, record: DeliveryRecord?) {
        lock.withLock {
            let worker = running.removeValue(forKey: id)
            if let record, worker?.task.isCancelled == false { append(record) }
            pump()
        }
    }

    private static func deliver(_ job: Job, send: Send, sleep: Sleep) async -> DeliveryRecord? {
        guard let data = try? CloudEvent.encode(job.activity) else { return job.record(.unavailable, attempts: 0) }
        for attempt in 1...3 {
            guard !Task.isCancelled else { return nil }
            let delay: Double?
            let failure: DeliveryRecord.Result
            do {
                let response = try await send(job.rule.destination.endpoint, data)
                if (200...299).contains(response.status) {
                    return job.record(.accepted(response.status), attempts: attempt)
                }
                failure = .rejected(response.status)
                delay = response.delay(at: .now, fallback: Double(attempt))
            } catch let error as URLError where transient.contains(error.code) {
                failure = .unavailable
                delay = Double(attempt)
            } catch WebhookError.missingCredential {
                return job.record(.credential, attempts: attempt)
            } catch {
                return job.record(.unavailable, attempts: attempt)
            }
            guard attempt < 3, let delay, delay <= 5 else { return job.record(failure, attempts: attempt) }
            do { try await sleep(delay) } catch { return nil }
        }
        return nil
    }

    private static let transient: Set<URLError.Code> = [
        .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet,
        .cannotFindHost, .dnsLookupFailed,
    ]
}
