import Foundation

/// Track the newest observed timestamp and the IDs tied at that timestamp.
/// Older records can reappear after pagination or an inbox state change.
struct ActivityWatermark {
    private var lastUpdate = Date.distantPast
    private var idsAtLastUpdate: Set<NotificationID> = []

    private var includedRead = false
    private var regressed: [NotificationID: Date] = [:]

    mutating func advance(
        with snapshot: NotificationSnapshot, previous: NotificationSnapshot?, includingRead: Bool
    ) -> [InboxNotification] {
        var activity: [InboxNotification] = []
        var newest = lastUpdate
        var newestIDs = idsAtLastUpdate
        var stale: [NotificationID: Date] = [:]
        for item in snapshot.notifications.values {
            if let previous {
                if let known = regressed[item.id] ?? previous.notifications[item.id]?.updatedAt {
                    if item.updatedAt > known { activity.append(item) }
                    if item.updatedAt < known { stale[item.id] = known }
                } else if item.isUnread || !includingRead || includedRead {
                    // Newly visible read history on scope expansion is not evidence of activity.
                    let tied = item.updatedAt == lastUpdate && !idsAtLastUpdate.contains(item.id)
                    if item.updatedAt > lastUpdate || tied {
                        activity.append(item)
                    }
                }
            }
            if item.updatedAt > newest {
                newest = item.updatedAt
                newestIDs.removeAll(keepingCapacity: true)
            }
            if item.updatedAt == newest {
                newestIDs.insert(item.id)
            }
        }
        regressed = stale
        includedRead = includingRead
        lastUpdate = newest
        idsAtLastUpdate = newestIDs
        return activity.sorted(by: InboxNotification.newestFirst)
    }
}
