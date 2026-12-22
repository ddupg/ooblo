import Foundation

/// Keep only the newest observed timestamp and the IDs tied at that timestamp.
/// Older records can reappear after pagination or an inbox state change.
struct ActivityWatermark {
    private var lastUpdate = Date.distantPast
    private var idsAtLastUpdate: Set<NotificationID> = []

    mutating func advance(
        with snapshot: NotificationSnapshot, previous: NotificationSnapshot?, supportsReadStatus: Bool
    ) -> [InboxNotification] {
        var activity: [InboxNotification] = []
        var newest = lastUpdate
        var newestIDs = idsAtLastUpdate
        for item in snapshot.notifications.values {
            if let previous, !supportsReadStatus || item.isUnread {
                let hasUpdate =
                    previous.notifications[item.id].map { item.updatedAt > $0.updatedAt }
                    ?? (item.updatedAt > lastUpdate
                        || (item.updatedAt == lastUpdate && !idsAtLastUpdate.contains(item.id)))
                if hasUpdate { activity.append(item) }
            }
            if item.updatedAt > newest {
                newest = item.updatedAt
                newestIDs.removeAll(keepingCapacity: true)
            }
            if item.updatedAt == newest {
                newestIDs.insert(item.id)
            }
        }
        lastUpdate = newest
        idsAtLastUpdate = newestIDs
        return activity.sorted(by: InboxNotification.newestFirst)
    }
}
