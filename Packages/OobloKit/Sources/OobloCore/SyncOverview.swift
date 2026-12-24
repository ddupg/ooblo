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
    public let queuedRefreshes: Set<AccountID>
    public let refreshSequence: UInt64
    public let accountsAwaitingReadSync: Set<AccountID>
}
