import Foundation

public struct ProviderDefinition: Identifiable, Sendable {
    public let id: ProviderID
    public let name: String
    public let groupingDefinitions: [GroupingDefinition]

    public init(id: ProviderID, name: String, groupingDefinitions: [GroupingDefinition] = []) {
        precondition(Set(groupingDefinitions.map(\.id)).count == groupingDefinitions.count)
        precondition(groupingDefinitions.filter(\.isDefault).count <= 1)
        self.id = id
        self.name = name
        self.groupingDefinitions = groupingDefinitions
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

    /// Return an outcome for each ID. Reject foreign IDs without issuing a remote operation for them.
    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) async -> NotificationActionResults
}

public enum MarkReadError: Error, Equatable {
    case accountUnavailable
    case notificationUnavailable
    case offline
    case inProgress
}
