#if OOBLO_BENCHMARK
    import Foundation
    import OobloCore

    struct BenchmarkNotification: Decodable {
        let accountID: String
        let remoteID: String
        let repository: String
        let title: String
        let url: URL
        let updatedAt: Date
        let reason: String
        let unread: Bool

        func notification(for account: AccountID, locallyRead: Bool) -> InboxNotification {
            let mapped: NotificationReason
            switch reason {
            case "mention": mapped = .mention
            case "review_requested": mapped = .reviewRequested
            default: mapped = .other(reason)
            }
            return InboxNotification(
                id: NotificationID(accountID: account, remoteID: remoteID),
                title: title, link: .direct(url), reference: "#\(remoteID)",
                icon: NotificationIcon(.system("doc.text"), label: "Document"),
                updatedAt: updatedAt, reason: mapped, isUnread: unread && !locallyRead, actions: [.markRead],
                groupIDs: ["repository": repository])
        }
    }

    actor BenchmarkSession: ProviderSession {
        private static let definition = ProviderDefinition(
            id: ProviderID("fixture"),
            name: "Fixture",
            supportsReadStatus: true, filterReasons: [.mention, .reviewRequested],
            groupingDefinitions: [GroupingDefinition(id: "repository", name: "Repository", isDefault: true)],
            inboxDetails: { item in
                let reason: String =
                    switch item.reason {
                    case .mention: "Mentioned you"
                    case .reviewRequested: "Review requested"
                    case .other(let label): label.replacingOccurrences(of: "_", with: " ").capitalized
                    }
                return [item.reference, reason].compactMap { $0 }.map(InboxDetail.text)
            })

        nonisolated let account: NotificationAccount
        nonisolated var provider: ProviderDefinition { Self.definition }
        private let rows: [BenchmarkNotification]
        private let groups: [GroupDescriptor]
        private var read: Set<String> = []
        private var revision = 0
        private(set) var polls = 0

        init(_ account: String, rows: [BenchmarkNotification]) {
            self.account = NotificationAccount(
                id: AccountID(providerID: Self.definition.id, stableID: account), name: account.capitalized)
            self.rows = rows
            groups = Set(rows.map(\.repository)).map { GroupDescriptor(id: $0, title: $0) }
        }

        func sync(validator: String?) throws -> NotificationSyncResult {
            try sync(validator: validator, includingRead: true)
        }

        func sync(validator: String?, includingRead: Bool) throws -> NotificationSyncResult {
            polls += 1
            let current = String(revision)
            let update: NotificationSyncResult.Update
            if current == validator {
                update = .unchanged
            } else {
                let snapshot = try NotificationSnapshot(
                    accountID: account.id,
                    notifications: rows.compactMap { row in
                        let item = row.notification(for: account.id, locallyRead: read.contains(row.remoteID))
                        return includingRead || item.isUnread ? item : nil
                    },
                    groupDescriptors: ["repository": groups])
                update = .snapshot(snapshot)
            }
            return NotificationSyncResult(update: update, validator: current, pollInterval: .seconds(60))
        }

        func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) -> NotificationActionResults {
            guard case .markRead = operation else {
                return Dictionary(
                    uniqueKeysWithValues: ids.map { ($0, .failure(ProviderSessionError.unsupportedOperation)) })
            }
            revision += 1
            return Dictionary(
                uniqueKeysWithValues: ids.map { id in
                    guard id.accountID == account.id else { return (id, .failure(ProviderSessionError.wrongAccount)) }
                    read.insert(id.remoteID)
                    return (id, .success(()))
                })
        }
    }
#endif
