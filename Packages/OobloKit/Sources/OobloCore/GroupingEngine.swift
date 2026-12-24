enum GroupingEngine {
    static func group(
        _ store: NotificationStore,
        in scope: InboxScope,
        reason: NotificationReason?,
        requestedMode: GroupingMode,
        readVisibility: InboxReadVisibility?
    ) -> InboxPresentation {
        let accounts = store.storedAccounts(in: scope)
        let providerIDs = Set(accounts.map { $0.account.id.providerID })
        var modes: [GroupingMode] = [.default, .timeline]
        if accounts.count > 1 || providerIDs.contains(where: { store.provider($0)?.supportsAccountMarkRead == true }) {
            modes.append(.account)
        }
        if providerIDs.count > 1 {
            modes.append(.provider)
        }
        if providerIDs.count == 1, let id = providerIDs.first, let provider = store.provider(id) {
            modes += provider.groupingDefinitions.map { .dimension(provider: id, id: $0.id) }
        }
        let mode = modes.contains(requestedMode) ? requestedMode : .default

        var buckets: [NotificationGroup.ID: [InboxNotification]] = [:]
        for account in accounts {
            guard let snapshot = account.snapshot else { continue }
            let provider = store.provider(account.account.id.providerID)
            let defaultDimension = provider?.defaultGroupingID
            let prefersRead = readVisibility?.showsRead(for: account.account.id) ?? true
            let showRead = provider?.supportsReadStatus != true || prefersRead
            for item in snapshot.notifications.values where showRead || item.isUnread {
                guard reason == nil || item.reason == reason else { continue }
                let id = groupID(for: item, in: snapshot, mode: mode, scope: scope, defaultDimension: defaultDimension)
                buckets[id, default: []].append(item)
            }
        }

        let groups = buckets.compactMap { (id, items) -> NotificationGroup? in
            let ordered = items.sorted(by: InboxNotification.newestFirst)
            guard let newest = ordered.first else { return nil }
            return NotificationGroup(
                id: id,
                descriptor: store.descriptor(for: id),
                notificationIDs: ordered.map(\.id),
                hasReadStatus: store.provider(newest.id.accountID.providerID)?.supportsReadStatus == true,
                canMarkRead: ordered.contains { $0.isUnread && $0.actions.contains(.markRead) },
                unreadCount: ordered.count(where: \.isUnread),
                latestUpdate: newest.updatedAt
            )
        }.sorted { lhs, rhs in
            if lhs.latestUpdate != rhs.latestUpdate {
                return lhs.latestUpdate > rhs.latestUpdate
            }
            return lhs.notificationIDs[0].sortsBefore(rhs.notificationIDs[0])
        }
        return InboxPresentation(availableModes: modes, mode: mode, groups: groups)
    }

    private static func groupID(
        for item: InboxNotification,
        in snapshot: NotificationSnapshot,
        mode: GroupingMode,
        scope: InboxScope,
        defaultDimension: GroupingDefinition.ID?
    ) -> NotificationGroup.ID {
        let account = item.id.accountID
        let dimension: GroupingDefinition.ID?
        switch mode {
        case .account: return .account(account)
        case .provider: return .provider(account.providerID)
        case .timeline: return .timeline(scope)
        case .default: dimension = defaultDimension
        case .dimension(_, let id): dimension = id
        }
        guard let dimension else { return .timeline(scope) }
        guard let group = item.groupIDs[dimension], snapshot.groupDescriptors[dimension]?[group] != nil else {
            return .ungrouped(account: account, dimension: dimension)
        }
        return .dimension(account: account, dimension: dimension, group: group)
    }
}
