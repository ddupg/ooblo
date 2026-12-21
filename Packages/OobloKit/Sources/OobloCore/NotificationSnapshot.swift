public struct NotificationSnapshot: Sendable {
    public enum ValidationError: Error, Equatable {
        case wrongAccount(NotificationID)
    }

    public let accountID: AccountID
    private(set) var notifications: [NotificationID: InboxNotification]
    private(set) var unread = UnreadSummary()
    let groupDescriptors: [GroupingDefinition.ID: [GroupDescriptor.ID: GroupDescriptor]]

    /// Duplicate IDs keep the newest notification. Equal timestamps prefer the last occurrence.
    public init(
        accountID: AccountID,
        notifications: [InboxNotification],
        groupDescriptors: [GroupingDefinition.ID: [GroupDescriptor]] = [:]
    ) throws {
        self.accountID = accountID
        var unique: [NotificationID: InboxNotification] = [:]
        unique.reserveCapacity(notifications.count)
        for item in notifications {
            guard item.id.accountID == accountID else {
                throw ValidationError.wrongAccount(item.id)
            }
            if let existing = unique[item.id], existing.updatedAt > item.updatedAt {
                continue
            }
            unique[item.id] = item
        }
        self.notifications = unique
        self.groupDescriptors = groupDescriptors.mapValues { descriptors in
            Dictionary(descriptors.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        }
        for item in unique.values where item.isUnread {
            unread.adjust(1, for: item.reason)
        }
    }

    mutating func applyMarkReadResults(_ results: NotificationActionResults) {
        for (id, result) in results {
            guard case .success = result, let item = notifications[id], item.isUnread else {
                continue
            }
            notifications[id]?.isUnread = false
            unread.adjust(-1, for: item.reason)
        }
    }
}
