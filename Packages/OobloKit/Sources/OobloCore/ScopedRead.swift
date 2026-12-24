import Foundation

public enum MarkReadScope: Hashable, Sendable {
    case account(AccountID)
    case group(account: AccountID, dimension: GroupingDefinition.ID, group: GroupDescriptor.ID)

    public var accountID: AccountID {
        switch self {
        case .account(let account), .group(let account, _, _): account
        }
    }

    var groupID: NotificationGroup.ID {
        switch self {
        case .account(let account): .account(account)
        case .group(let account, let dimension, let group):
            .dimension(account: account, dimension: dimension, group: group)
        }
    }

    func contains(_ item: InboxNotification) -> Bool {
        guard item.id.accountID == accountID else { return false }
        switch self {
        case .account: return true
        case .group(_, let dimension, let group): return item.groupIDs[dimension] == group
        }
    }
}

/// Bind a scoped action to the account registration that the user saw.
public struct ScopedReadTarget: Hashable, Sendable {
    public let scope: MarkReadScope
    let registration: NotificationStore.Registration
}

public enum ScopedMarkReadResult: Sendable {
    case completed
    case awaitingSync
    /// Return every unread, writable ID in the requested scope through the cutoff if it can be enumerated completely.
    /// The coordinator will submit the IDs using the existing notification action.
    case enumerated(Set<NotificationID>)
}

public enum ScopedReadOutcome: Sendable {
    case completed
    case awaitingSync
    case notifications(NotificationActionResults)
}

extension NotificationStore {
    public func scopedReadTarget(for group: NotificationGroup.ID) -> ScopedReadTarget? {
        let scope: MarkReadScope
        switch group {
        case .account(let account):
            guard provider(account.providerID)?.supportsAccountMarkRead == true else { return nil }
            scope = .account(account)
        case .dimension(let account, let dimension, let id):
            guard
                let definition = provider(account.providerID)?.groupingDefinitions.first(where: { $0.id == dimension }),
                definition.supportsScopedMarkRead, descriptor(for: group) != nil
            else { return nil }
            scope = .group(account: account, dimension: dimension, group: id)
        default:
            return nil
        }
        guard let registration = storedAccounts(in: .account(scope.accountID)).first?.registration else { return nil }
        return ScopedReadTarget(scope: scope, registration: registration)
    }

    func unreadNotifications(in scope: MarkReadScope, through cutoff: Date) -> some Collection<NotificationID> {
        let notifications = snapshot(for: scope.accountID)?.notifications ?? [:]
        return notifications.values.lazy.filter {
            $0.isUnread && $0.updatedAt <= cutoff && $0.actions.contains(.markRead) && scope.contains($0)
        }.map(\.id)
    }
}
