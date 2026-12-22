import Foundation

/// A system alert carries only a lookup key. Resolve destinations from the current provider snapshot.
public struct NotificationAlert: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        let remoteID: String
        let updatedAt: Date
    }

    public let accountID: AccountID
    let item: Item?

    public init?(accountID: AccountID, activity: [InboxNotification]) {
        guard let first = activity.first, activity.allSatisfy({ $0.id.accountID == accountID }) else { return nil }
        self.accountID = accountID
        item = activity.count == 1 ? Item(remoteID: first.id.remoteID, updatedAt: first.updatedAt) : nil
    }

    public enum Destination: Sendable, Equatable {
        case open(URL, ReadTarget?)
        case inbox(AccountID)
        case unavailable(AccountID?)
    }
}

extension NotificationCoordinator {
    /// Restore and initial sync may still be in progress after launching from Notification Center.
    public func destination(for alert: NotificationAlert) async -> NotificationAlert.Destination {
        let account = alert.accountID
        guard snapshot().account(account) != nil else { return .unavailable(nil) }
        guard let item = alert.item else { return .inbox(account) }
        if snapshot().snapshot(for: account) == nil { await waitForInitialSnapshot(account) }
        let store = snapshot()
        let id = NotificationID(accountID: account, remoteID: item.remoteID)
        guard let current = store.notification(id), current.updatedAt == item.updatedAt, let link = current.link else {
            return .unavailable(store.account(account)?.id)
        }

        let target: ReadTarget? = if case .inbox = link { nil } else { store.readTarget(for: id) }
        do {
            let url = try await resolveLink(for: id)
            guard snapshot().notification(id)?.updatedAt == item.updatedAt else {
                return .unavailable(snapshot().account(account)?.id)
            }
            return .open(url, target)
        } catch {
            return .unavailable(snapshot().account(account)?.id)
        }
    }

    private func waitForInitialSnapshot(_ account: AccountID) async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in await self.changes() {
                    let state = await self.overview()
                    // The first network path may arrive after credentials have been restored.
                    guard let status = state.accounts[account],
                        status == .syncing || status == .waiting
                    else { return }
                }
            }
            group.addTask { try? await Task.sleep(for: .seconds(3)) }
            await group.next()
            group.cancelAll()
        }
    }
}
