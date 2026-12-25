import Foundation

/// In-memory state. Its owner serializes updates and keeps sessions outside the store.
public struct NotificationStore: Sendable {
    /// Carry this with in-flight work so a removed connection cannot update a later registration.
    public struct Registration: Hashable, Sendable {
        public let accountID: AccountID
        fileprivate let generation = UUID()
    }

    struct StoredAccount: Sendable {
        let account: NotificationAccount
        let registration: Registration
        var snapshot: NotificationSnapshot?
    }

    private var accountsByID: [AccountID: StoredAccount] = [:]
    private var providersByID: [ProviderID: ProviderDefinition] = [:]

    /// Changes only when a presentation may need rebuilding. Copies share the revision until mutation.
    public private(set) var revision = UUID()

    public init() {}

    public var accounts: [NotificationAccount] {
        accountsByID.values.map(\.account)
    }

    public func provider(_ id: ProviderID) -> ProviderDefinition? {
        providersByID[id]
    }

    public func account(_ id: AccountID) -> NotificationAccount? {
        accountsByID[id]?.account
    }

    /// Include the source only when it is needed to tell accounts apart.
    public func displayName(for id: AccountID) -> String? {
        guard let account = account(id) else { return nil }
        let matches = accountsByID.values.lazy.map(\.account).filter { $0.name == account.name && $0.id != id }
        guard !matches.isEmpty else { return account.name }
        let source = provider(id.providerID)?.name ?? id.providerID.rawValue
        let label = "\(account.name) · \(source)"
        if matches.contains(where: { $0.id.providerID == id.providerID }) {
            return "\(label) · \(id.stableID)"
        }
        return label
    }

    public func notification(_ id: NotificationID) -> InboxNotification? {
        accountsByID[id.accountID]?.snapshot?.notifications[id]
    }

    public func registration(for account: AccountID) -> Registration? {
        accountsByID[account]?.registration
    }

    public func readTarget(for id: NotificationID) -> ReadTarget? {
        guard let account = accountsByID[id.accountID], let item = account.snapshot?.notifications[id],
            item.isUnread, item.actions.contains(.markRead)
        else { return nil }
        return ReadTarget(id: id, registration: account.registration, updatedAt: item.updatedAt)
    }

    func unavailableReadResult(for id: NotificationID) -> Result<Void, any Error> {
        guard accountsByID[id.accountID] != nil else { return .failure(MarkReadError.accountUnavailable) }
        if let item = notification(id), !item.isUnread { return .success(()) }
        return .failure(MarkReadError.notificationUnavailable)
    }

    func snapshot(for account: AccountID) -> NotificationSnapshot? {
        accountsByID[account]?.snapshot
    }

    /// Start a registration. Replacing a session for the same account keeps its last snapshot.
    @discardableResult
    public mutating func register(_ account: NotificationAccount, provider: ProviderDefinition) -> Registration {
        precondition(account.id.providerID == provider.id)
        let registration = Registration(accountID: account.id)
        let snapshot = accountsByID[account.id]?.snapshot
        accountsByID[account.id] = StoredAccount(account: account, registration: registration, snapshot: snapshot)
        providersByID[provider.id] = provider
        revision = UUID()
        return registration
    }

    public mutating func removeAccount(_ id: AccountID) {
        guard accountsByID.removeValue(forKey: id) != nil else { return }
        revision = UUID()
        if !accountsByID.keys.contains(where: { $0.providerID == id.providerID }) {
            providersByID.removeValue(forKey: id.providerID)
        }
    }

    @discardableResult
    public mutating func apply(_ result: NotificationSyncResult, to registration: Registration) -> Bool {
        let id = registration.accountID
        guard accountsByID[id]?.registration == registration else { return false }
        if case .snapshot(let snapshot) = result.update {
            guard snapshot.accountID == id else { return false }
            accountsByID[id]?.snapshot = snapshot
            revision = UUID()
        }
        return true
    }

    /// Apply confirmed successes after a mark-read operation. Unknown IDs and failures keep their previous state.
    @discardableResult
    public mutating func applyMarkReadResults(
        _ results: NotificationActionResults,
        to registration: Registration
    ) -> Bool {
        let id = registration.accountID
        guard accountsByID[id]?.registration == registration else { return false }
        let previous = accountsByID[id]?.snapshot?.unread
        accountsByID[id]?.snapshot?.applyMarkReadResults(results)
        if previous != accountsByID[id]?.snapshot?.unread { revision = UUID() }
        return true
    }

    public func supportsReadStatus(in scope: InboxScope) -> Bool {
        storedAccounts(in: scope).contains { provider($0.account.id.providerID)?.supportsReadStatus == true }
    }

    public func filterReasons(in scope: InboxScope) -> Set<NotificationReason> {
        var reasons = Set<NotificationReason>()
        for account in storedAccounts(in: scope) {
            if let definition = provider(account.account.id.providerID) {
                reasons.formUnion(definition.filterReasons)
            }
        }
        return reasons
    }

    public func unreadSummary(in scope: InboxScope = .all) -> UnreadSummary {
        var summary = UnreadSummary()
        for account in storedAccounts(in: scope) {
            if let unread = account.snapshot?.unread {
                summary.add(unread)
            }
        }
        return summary
    }

    public func inbox(
        in scope: InboxScope = .all,
        reason: NotificationReason? = nil,
        grouping: GroupingMode = .default,
        readVisibility: InboxReadVisibility? = nil
    ) -> InboxPresentation {
        GroupingEngine.group(self, in: scope, reason: reason, requestedMode: grouping, readVisibility: readVisibility)
    }

    func storedAccounts(in scope: InboxScope) -> [StoredAccount] {
        switch scope {
        case .all:
            Array(accountsByID.values)
        case .provider(let id):
            accountsByID.values.filter { $0.account.id.providerID == id }
        case .account(let id):
            accountsByID[id].map { [$0] } ?? []
        }
    }

    func descriptor(for id: NotificationGroup.ID) -> GroupDescriptor? {
        guard case .dimension(let account, let dimension, let group) = id else { return nil }
        return accountsByID[account]?.snapshot?.groupDescriptors[dimension]?[group]
    }
}
