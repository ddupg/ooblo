import Foundation

extension NotificationCoordinator {
    typealias ThreadReadJob = Task<NotificationActionResults, Never>
    typealias ScopedReadJob = Task<ScopedReadOutcome, any Error>

    enum ReadJob: Sendable {
        case threads(Set<ReadTarget>, ThreadReadJob)
        case scope(ScopedReadJob)

        func wait() async {
            switch self {
            case .threads(_, let task): _ = await task.value
            case .scope(let task): _ = await task.result
            }
        }

        func cancel() {
            switch self {
            case .threads(_, let task): task.cancel()
            case .scope(let task): task.cancel()
            }
        }
    }

    public func markRead(_ target: ScopedReadTarget, through cutoff: Date) async throws -> ScopedReadOutcome {
        try Task.checkCancellation()
        let registration = target.registration
        while let previous = activeWrites.first(where: { $0.key.accountID == registration.accountID })?.value {
            await previous.wait()
            try Task.checkCancellation()
        }
        guard connections[registration.accountID]?.registration == registration else {
            throw MarkReadError.accountUnavailable
        }
        let precedingSync = activeSyncs[registration]
        let task = ScopedReadJob { [weak self] in
            await precedingSync?.value
            guard let self else { throw MarkReadError.accountUnavailable }
            return try await performScopedRead(target, through: cutoff)
        }
        activeWrites[registration] = .scope(task)
        pump()
        return try await task.value
    }

    private func performScopedRead(_ target: ScopedReadTarget, through cutoff: Date) async throws -> ScopedReadOutcome {
        let registration = target.registration
        defer {
            activeWrites.removeValue(forKey: registration)
            pump()
        }
        let connection = try readConnection(for: registration)
        let scope = target.scope
        guard store.scopedReadTarget(for: scope.groupID) == target else {
            throw ProviderSessionError.unsupportedOperation
        }
        do {
            let result = try await connection.session.markRead(
                in: scope, through: cutoff, group: store.descriptor(for: scope.groupID))
            return try await applyScopedRead(result, to: target, through: cutoff)
        } catch {
            if var current = connections[registration.accountID], current.registration == registration {
                current.recordFailure(error, clock: clock)
                current.validator = nil
                connections[registration.accountID] = current
                publish()
            }
            throw error
        }
    }

    private func readConnection(for registration: NotificationStore.Registration) throws -> Connection {
        try Task.checkCancellation()
        guard let current = connections[registration.accountID], current.registration == registration else {
            throw MarkReadError.accountUnavailable
        }
        guard isOnline else { throw MarkReadError.offline }
        if let error = current.requestError(at: clock.now()) { throw error }
        return current
    }

    private func applyScopedRead(
        _ result: ScopedMarkReadResult, to target: ScopedReadTarget, through cutoff: Date
    ) async throws -> ScopedReadOutcome {
        let registration = target.registration
        let scope = target.scope
        let account = registration.accountID
        try Task.checkCancellation()
        guard var current = connections[account], current.registration == registration else {
            throw MarkReadError.accountUnavailable
        }
        let outcome: ScopedReadOutcome
        switch result {
        case .completed:
            let ids = store.unreadNotifications(in: scope, through: cutoff)
            let successes = Dictionary(uniqueKeysWithValues: ids.map { ($0, Result<Void, any Error>.success(())) })
            store.applyMarkReadResults(successes, to: registration)
            outcome = .completed
        case .awaitingSync:
            current.pendingScopedReads[scope] = max(current.pendingScopedReads[scope] ?? cutoff, cutoff)
            outcome = .awaitingSync
        case .enumerated(let ids):
            return try await writeEnumeratedReadIDs(ids, registration: registration)
        }
        current.validator = nil
        connections[account] = current
        publish()
        return outcome
    }

    private func writeEnumeratedReadIDs(
        _ ids: Set<NotificationID>, registration: NotificationStore.Registration
    ) async throws -> ScopedReadOutcome {
        guard ids.allSatisfy({ $0.accountID == registration.accountID }) else {
            throw ProviderSessionError.wrongAccount
        }
        guard !ids.isEmpty else { return .completed }
        return .notifications(try await writeReadIDs(ids, using: readConnection(for: registration)))
    }

    private func writeReadIDs(
        _ ids: Set<NotificationID>, using connection: Connection
    ) async throws -> NotificationActionResults {
        let registration = connection.registration
        let accountID = registration.accountID
        let response = await connection.session.perform(.markRead, on: ids)
        guard var current = connections[accountID], current.registration == registration, !Task.isCancelled else {
            throw MarkReadError.accountUnavailable
        }
        let results = Dictionary(
            uniqueKeysWithValues: ids.map {
                ($0, response[$0] ?? .failure(MarkReadError.notificationUnavailable))
            })
        for result in results.values {
            if case .failure(let error) = result { current.recordFailure(error, clock: clock) }
        }
        current.validator = nil
        store.applyMarkReadResults(results, to: registration)
        connections[accountID] = current
        publish()
        return results
    }

    public func markRead(_ targets: Set<ReadTarget>) async -> NotificationActionResults {
        var results: NotificationActionResults = [:]
        var jobs: [(Set<ReadTarget>, ThreadReadJob)] = []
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

    private func queueMarkRead(
        _ targets: Set<ReadTarget>, registration: NotificationStore.Registration
    ) -> ThreadReadJob {
        if case .threads(let queued, let task) = activeWrites[registration], targets.isSubset(of: queued) {
            return task
        }
        if let previous = activeWrites.first(where: { $0.key.accountID == registration.accountID })?.value {
            return Task { [self] in
                await previous.wait()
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
        activeWrites[registration] = .threads(targets, task)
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
        do {
            return try await writeReadIDs(Set(pending), using: connection).merging(skipped) { first, _ in first }
        } catch {
            return failures(for: ids, with: error)
        }
    }

    private func failures(
        for ids: some Sequence<NotificationID>, with error: any Error
    ) -> NotificationActionResults {
        Dictionary(uniqueKeysWithValues: ids.map { ($0, .failure(error)) })
    }
}
