import Foundation

public struct ProviderDefinition: Identifiable, Sendable {
    public let id: ProviderID
    public let name: String
    /// Providers without read status report `isUnread` as false.
    public let supportsReadStatus: Bool
    public let filterReasons: Set<NotificationReason>
    public let activityFields: [ActivityField]
    public let groupingDefinitions: [GroupingDefinition]
    /// The session can apply the full account scope or enumerate it completely.
    public let supportsAccountMarkRead: Bool
    /// Row metadata in display order. Compute it from the notification without I/O.
    public let inboxDetails: @Sendable (InboxNotification) -> [InboxDetail]

    public init(
        id: ProviderID, name: String, supportsReadStatus: Bool = false,
        filterReasons: Set<NotificationReason> = [],
        activityFields: [ActivityField] = [],
        groupingDefinitions: [GroupingDefinition] = [],
        supportsAccountMarkRead: Bool = false,
        inboxDetails: @escaping @Sendable (InboxNotification) -> [InboxDetail] = { item in
            item.reference.map { [.text($0)] } ?? []
        }
    ) {
        precondition(Set(groupingDefinitions.map(\.id)).count == groupingDefinitions.count)
        precondition(groupingDefinitions.filter(\.isDefault).count <= 1)
        self.activityFields = [.title] + activityFields
        precondition(Set(self.activityFields.map(\.id)).count == self.activityFields.count)
        self.id = id
        self.name = name
        self.supportsReadStatus = supportsReadStatus
        self.filterReasons = filterReasons
        self.groupingDefinitions = groupingDefinitions
        self.supportsAccountMarkRead = supportsAccountMarkRead
        self.inboxDetails = inboxDetails
    }

    var defaultGroupingID: GroupingDefinition.ID? {
        groupingDefinitions.first(where: \.isDefault)?.id ?? groupingDefinitions.first?.id
    }
}

public struct NotificationSyncResult: Sendable {
    public enum Update: Sendable {
        case snapshot(NotificationSnapshot)
        case unchanged
    }

    public let update: Update
    /// Opaque to the core. The caller keeps the validator with the account that received it.
    public let validator: String?
    public let pollInterval: Duration?

    public init(update: Update, validator: String? = nil, pollInterval: Duration? = nil) {
        self.update = update
        self.validator = validator
        self.pollInterval = pollInterval
    }
}

public enum ProviderSessionError: Error, Equatable {
    case authenticationRequired
    case rateLimited(retryAt: Date?)
    case wrongAccount
    case unsupportedOperation
}

public enum NotificationOperation: Sendable {
    case markRead
    case complete
    case snooze(until: Date)

    public var action: NotificationAction {
        switch self {
        case .markRead: .markRead
        case .complete: .complete
        case .snooze: .snooze
        }
    }
}

public typealias NotificationActionResults = [NotificationID: Result<Void, any Error>]

/// One authenticated account. The caller serializes sync and writes within this session.
public protocol ProviderSession: Sendable {
    var account: NotificationAccount { get }
    var provider: ProviderDefinition { get }

    /// Return a complete account snapshot or unchanged. A failed page fails the sync.
    func sync(validator: String?) async throws -> NotificationSyncResult

    /// A provider may omit read items when the account only displays unread notifications.
    func sync(validator: String?, includingRead: Bool) async throws -> NotificationSyncResult

    /// Resolve a link for this account. Reject foreign IDs before making a request.
    func resolveLink(_ endpoint: URL, for id: NotificationID) async throws -> URL

    /// Resolve distinct provider-defined row keys in one batch. Reject foreign IDs before making a request.
    /// Omit keys whose text is unavailable.
    func resolveInboxDetails(_ requests: [InboxDetailRequest]) async throws -> [String: String]

    /// Return an outcome for each ID. Reject foreign IDs without issuing a remote operation for them.
    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) async -> NotificationActionResults

    /// Mark notifications updated through the cutoff. The descriptor is present for group scopes.
    func markRead(
        in scope: MarkReadScope, through cutoff: Date, group: GroupDescriptor?
    ) async throws -> ScopedMarkReadResult
}

extension ProviderSession {
    public func markRead(
        in scope: MarkReadScope, through cutoff: Date, group: GroupDescriptor?
    ) async throws -> ScopedMarkReadResult {
        throw ProviderSessionError.unsupportedOperation
    }

    public func sync(validator: String?, includingRead: Bool) async throws -> NotificationSyncResult {
        try await sync(validator: validator)
    }

    public func resolveLink(_ endpoint: URL, for id: NotificationID) async throws -> URL {
        throw ProviderSessionError.unsupportedOperation
    }

    public func resolveInboxDetails(_ requests: [InboxDetailRequest]) async throws -> [String: String] {
        throw ProviderSessionError.unsupportedOperation
    }
}

public enum NotificationLinkError: Error, Equatable {
    case unavailable
    case offline
}

public enum MarkReadError: Error, Equatable {
    case accountUnavailable
    case notificationUnavailable
    case offline
}
