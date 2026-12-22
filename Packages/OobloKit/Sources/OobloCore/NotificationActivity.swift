import Foundation

/// Providers keep compact, safe fields on each row and materialize attributes on demand.
public protocol ActivityMetadata: Sendable {
    var attributes: [String: String] { get }
    var subject: String? { get }
}

/// An observation has one identity even when multiple destinations consume it.
public struct NotificationActivity: Identifiable, Sendable {
    public let id = UUID()
    public let account: NotificationAccount
    public let notification: InboxNotification

    public init(account: NotificationAccount, notification: InboxNotification) {
        precondition(account.id == notification.id.accountID)
        self.account = account
        self.notification = notification
    }
}

/// Synchronous handoff in snapshot order. Implementations must enqueue without waiting for I/O.
public protocol ActivitySink: Sendable {
    func receive(_ activity: NotificationActivity)
    func cancel(for account: AccountID)
}

extension NotificationCoordinator.Connection {
    func alerts(afterForwarding items: [InboxNotification], to sink: (any ActivitySink)?) -> [InboxNotification] {
        if let sink {
            for item in items { sink.receive(NotificationActivity(account: session.account, notification: item)) }
        }
        return session.provider.supportsReadStatus ? items.filter(\.isUnread) : items
    }
}
