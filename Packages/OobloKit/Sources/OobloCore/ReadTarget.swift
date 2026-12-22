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
