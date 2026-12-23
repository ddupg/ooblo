import Foundation

public enum InboxDetail: Equatable, Sendable {
    case text(String)
    /// An opaque key for one notification. Change it when cached text is no longer valid.
    case deferred(String)
}

extension NotificationCoordinator {
    public func resolveLink(for id: NotificationID) async throws -> URL {
        guard let link = snapshot().notification(id)?.link else { throw NotificationLinkError.unavailable }
        switch link {
        case .direct(let url), .inbox(let url):
            return url
        case .deferred(let endpoint):
            let url = try await requestDetails(for: id) { session in
                try await session.resolveLink(endpoint, for: id)
            }
            guard snapshot().notification(id)?.link == link else { throw NotificationLinkError.unavailable }
            return url
        }
    }

    public func resolveInboxDetail(_ key: String, for id: NotificationID) async throws -> String? {
        guard hasInboxDetail(key, for: id) else { return nil }
        let text = try await requestDetails(for: id) { session in
            try await session.resolveInboxDetail(key, for: id)
        }
        return hasInboxDetail(key, for: id) ? text : nil
    }

    private func hasInboxDetail(_ key: String, for id: NotificationID) -> Bool {
        let store = snapshot()
        guard let item = store.notification(id), let provider = store.provider(id.accountID.providerID) else {
            return false
        }
        return provider.inboxDetails(item).contains(.deferred(key))
    }
}
