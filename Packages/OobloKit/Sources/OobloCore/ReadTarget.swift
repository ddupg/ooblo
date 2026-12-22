import Foundation

/// The account registration and notification version seen when the user chose to mark it read.
public struct ReadTarget: Hashable, Sendable {
    public let id: NotificationID
    let registration: NotificationStore.Registration
    let updatedAt: Date
}

extension NotificationCoordinator {
    public func markRead(_ ids: Set<NotificationID>) async -> NotificationActionResults {
        let store = snapshot()
        var results: NotificationActionResults = [:]
        var targets = Set<ReadTarget>()
        for id in ids {
            if let target = store.readTarget(for: id) {
                targets.insert(target)
            } else {
                results[id] = store.unavailableReadResult(for: id)
            }
        }
        return await markRead(targets).merging(results) { first, _ in first }
    }
}

/// Take one exact thread per account per round so that pending polls and cancellation can run between writes.
public struct ReadBatch {
    private var pending: [AccountID: [ReadTarget]]
    public private(set) var remaining: Int

    public init(_ targets: Set<ReadTarget>) {
        pending = Dictionary(grouping: targets, by: \.id.accountID)
        remaining = targets.count
    }

    public mutating func nextRound() -> Set<ReadTarget> {
        var round = Set<ReadTarget>()
        for id in Array(pending.keys) {
            if let target = pending[id]?.popLast() {
                round.insert(target)
                remaining -= 1
            }
            if pending[id]?.isEmpty == true { pending[id] = nil }
        }
        return round
    }
}
