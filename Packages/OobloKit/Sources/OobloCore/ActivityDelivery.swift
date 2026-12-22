import Foundation

/// Keep at most one outstanding system alert per account. A newer summary supersedes a pending alert.
struct ActivityDelivery: Sendable {
    let handler: NotificationCoordinator.ActivityHandler
    private var pending: [AccountID: Task<Void, Never>] = [:]

    init(handler: @escaping NotificationCoordinator.ActivityHandler) {
        self.handler = handler
    }

    mutating func enqueue(_ account: NotificationAccount, _ activity: [InboxNotification]) {
        cancel(account.id)
        pending[account.id] = Task { [handler] in
            guard !Task.isCancelled else { return }
            await handler(account, activity)
        }
    }

    mutating func cancel(_ account: AccountID) {
        pending.removeValue(forKey: account)?.cancel()
    }

    func cancelAll() {
        for task in pending.values { task.cancel() }
    }
}
