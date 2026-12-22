import Foundation
import OobloCore

actor StubProviderSession: ProviderSession {
    let account: NotificationAccount
    let provider: ProviderDefinition
    private let snapshot: NotificationSnapshot
    private(set) var syncCalls = 0
    private(set) var operationCalls = 0

    init(account: NotificationAccount, provider: ProviderDefinition, snapshot: NotificationSnapshot) {
        self.account = account
        self.provider = provider
        self.snapshot = snapshot
    }

    func sync(validator: String?) -> NotificationSyncResult {
        syncCalls += 1
        let update: NotificationSyncResult.Update = validator == "current" ? .unchanged : .snapshot(snapshot)
        return NotificationSyncResult(update: update, validator: "current", pollInterval: .seconds(60))
    }

    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) -> NotificationActionResults {
        operationCalls += 1
        return ids.reduce(into: [:]) { results, id in
            if id.accountID != account.id {
                results[id] = .failure(ProviderSessionError.wrongAccount)
            } else if operation.action != .markRead {
                results[id] = .failure(ProviderSessionError.unsupportedOperation)
            } else {
                results[id] = .success(())
            }
        }
    }
}

enum StubProvider {
    static let grouped = ProviderDefinition(
        id: ProviderID("grouped"),
        name: "Grouped",
        supportsReadStatus: true,
        groupingDefinitions: [
            GroupingDefinition(id: "team", name: "Team"),
            GroupingDefinition(id: "project", name: "Project", isDefault: true),
        ]
    )
    static let ungrouped = ProviderDefinition(id: ProviderID("ungrouped"), name: "Ungrouped", supportsReadStatus: true)

    static func account(_ stableID: String, provider: ProviderDefinition = grouped) -> NotificationAccount {
        NotificationAccount(id: AccountID(providerID: provider.id, stableID: stableID), name: stableID)
    }

    static func item(
        _ remoteID: String,
        account: NotificationAccount,
        time: TimeInterval = 0,
        reason: NotificationReason = .mention,
        unread: Bool = true,
        memberships: [String: String] = ["project": "shared", "team": "shared"]
    ) -> InboxNotification {
        InboxNotification(
            id: NotificationID(accountID: account.id, remoteID: remoteID),
            title: "Shared pull request",
            link: URL(string: "https://example.com/pull/1").map(NotificationLink.direct),
            updatedAt: Date(timeIntervalSince1970: time),
            reason: reason,
            isUnread: unread,
            actions: [.markRead],
            groupIDs: memberships
        )
    }

    static func snapshot(
        _ account: NotificationAccount,
        _ items: [InboxNotification],
        projectTitle: String = "Shared",
        provider: ProviderDefinition = grouped
    ) throws -> NotificationSnapshot {
        let descriptors =
            provider.id == grouped.id
            ? [
                "project": [
                    GroupDescriptor(id: "shared", title: projectTitle),
                    GroupDescriptor(id: "separate", title: "Shared"),
                ],
                "team": [GroupDescriptor(id: "shared", title: "Team")],
            ] : [:]
        return try NotificationSnapshot(accountID: account.id, notifications: items, groupDescriptors: descriptors)
    }

    static func session(
        _ account: NotificationAccount, _ items: [InboxNotification], provider: ProviderDefinition = grouped
    ) throws -> StubProviderSession {
        try StubProviderSession(
            account: account, provider: provider, snapshot: snapshot(account, items, provider: provider))
    }
}
