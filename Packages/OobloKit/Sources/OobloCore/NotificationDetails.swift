import Foundation

public enum InboxDetail: Equatable, Sendable {
    case text(String)
    /// An opaque key for reusable text within one account. Change it when that text is no longer valid.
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

    public func resolveInboxDetails(
        _ requests: Set<InboxDetailRequest>, in registration: NotificationStore.Registration
    ) async throws -> [InboxDetailRequest: String] {
        try Task.checkCancellation()
        let account = registration.accountID
        guard requests.allSatisfy({ $0.id.accountID == account }) else { throw ProviderSessionError.wrongAccount }
        guard connections[account]?.registration == registration else { throw NotificationLinkError.unavailable }

        let valid = requests.filter(hasInboxDetail)
        let representatives = Dictionary(valid.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let now = clock.now()
        var resolved: [String: String] = [:]
        let missing = representatives.keys.sorted().compactMap { key -> InboxDetailRequest? in
            if let cached = connections[account]?.inboxDetails.entry(for: key, at: now) {
                resolved[key] = cached.text
                return nil
            }
            return representatives[key]
        }

        let batchSize = 24
        for start in stride(from: 0, to: missing.count, by: batchSize) {
            guard isOnline else { break }
            let batch = missing[start..<min(start + batchSize, missing.count)]
            do {
                let fetched = try await fetchInboxDetailBatch(batch, in: registration)
                resolved.merge(fetched, uniquingKeysWith: { _, new in new })
            } catch {
                try Task.checkCancellation()
                if resolved.isEmpty { throw error }
                break
            }
        }
        guard connections[account]?.registration == registration else { throw NotificationLinkError.unavailable }
        return Dictionary(
            uniqueKeysWithValues: valid.compactMap { request in
                guard hasInboxDetail(request), let text = resolved[request.key] else { return nil }
                return (request, text)
            })
    }

    private func fetchInboxDetailBatch(
        _ requests: ArraySlice<InboxDetailRequest>, in registration: NotificationStore.Registration
    ) async throws -> [String: String] {
        let batch = requests.filter(hasInboxDetail)
        guard let first = batch.first else { return [:] }
        let fetched = try await requestDetails(for: first.id, in: registration) { session in
            try await session.resolveInboxDetails(batch)
        }
        try Task.checkCancellation()
        let account = registration.accountID
        guard connections[account]?.registration == registration else { throw NotificationLinkError.unavailable }
        let keys = Set(batch.filter(hasInboxDetail).map(\.key))
        connections[account]?.inboxDetails.insert(fetched, for: keys, at: clock.now())
        return fetched.filter { keys.contains($0.key) }
    }

    private func hasInboxDetail(_ request: InboxDetailRequest) -> Bool {
        guard let item = store.notification(request.id), let provider = store.provider(request.id.accountID.providerID)
        else { return false }
        return provider.inboxDetails(item).contains(.deferred(request.key))
    }
}

public struct InboxDetailRequest: Hashable, Sendable {
    public let id: NotificationID
    public let key: String

    public init(id: NotificationID, key: String) {
        self.id = id
        self.key = key
    }
}

struct InboxDetailCache {
    struct Entry {
        let text: String?
        let insertedAt: Duration

        var expiresAt: Duration { insertedAt + .seconds(text == nil ? 300 : 86_400) }
    }

    private var entries: [String: Entry] = [:]
    static let capacity = 256

    func entry(for key: String, at now: Duration) -> Entry? {
        guard let entry = entries[key], now < entry.expiresAt else { return nil }
        return entry
    }

    mutating func insert(_ texts: [String: String], for keys: Set<String>, at now: Duration) {
        for key in keys { entries[key] = Entry(text: texts[key], insertedAt: now) }
        guard entries.count > Self.capacity else { return }
        entries = entries.filter { now < $0.value.expiresAt }
        let excess = max(0, entries.count - Self.capacity)
        let oldest = entries.sorted { $0.value.insertedAt < $1.value.insertedAt }.prefix(excess)
        for (key, _) in oldest { entries.removeValue(forKey: key) }
    }
}
