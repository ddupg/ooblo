import Foundation

public struct ProviderID: Codable, Hashable, Sendable {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }
}

public struct AccountID: Codable, Hashable, Sendable {
    public let providerID: ProviderID
    public let stableID: String

    /// Include the service instance or workspace in stableID when the remote account ID is only locally unique.
    public init(providerID: ProviderID, stableID: String) {
        self.providerID = providerID
        self.stableID = stableID
    }
}

public struct NotificationID: Hashable, Sendable {
    public let accountID: AccountID
    public let remoteID: String

    public init(accountID: AccountID, remoteID: String) {
        self.accountID = accountID
        self.remoteID = remoteID
    }

    func sortsBefore(_ other: Self) -> Bool {
        let account = (accountID.providerID.rawValue, accountID.stableID)
        let otherAccount = (other.accountID.providerID.rawValue, other.accountID.stableID)
        return account == otherAccount ? remoteID < other.remoteID : account < otherAccount
    }
}

public struct NotificationAccount: Identifiable, Sendable {
    public let id: AccountID
    public let name: String

    public init(id: AccountID, name: String) {
        self.id = id
        self.name = name
    }
}

public enum NotificationReason: Hashable, Sendable {
    case mention
    case reviewRequested
    case other(String)
}

public enum NotificationAction: Hashable, Sendable {
    case markRead
    case complete
    case snooze
}

public enum NotificationLink: Equatable, Sendable {
    case direct(URL)
    case deferred(URL)
    case inbox(URL)
}

public struct NotificationIcon: Sendable {
    public enum Source: Sendable {
        case system(String)
        case asset(String, bundle: Bundle)
    }

    public let source: Source
    public let label: String

    public init(_ source: Source, label: String) {
        self.source = source
        self.label = label
    }
}

public struct InboxNotification: Identifiable, Sendable {
    public let id: NotificationID
    public let title: String
    public let link: NotificationLink?
    public let reference: String?
    public let activityMetadata: (any ActivityMetadata)?
    public let icon: NotificationIcon?
    public let updatedAt: Date
    public let reason: NotificationReason
    public internal(set) var isUnread: Bool
    public let actions: Set<NotificationAction>
    public let groupIDs: [GroupingDefinition.ID: GroupDescriptor.ID]

    public init(
        id: NotificationID,
        title: String,
        link: NotificationLink? = nil,
        reference: String? = nil,
        activityMetadata: (any ActivityMetadata)? = nil,
        icon: NotificationIcon? = nil,
        updatedAt: Date,
        reason: NotificationReason,
        isUnread: Bool,
        actions: Set<NotificationAction> = [],
        groupIDs: [GroupingDefinition.ID: GroupDescriptor.ID] = [:]
    ) {
        self.id = id
        self.title = title
        self.link = link
        self.reference = reference
        self.activityMetadata = activityMetadata
        self.icon = icon
        self.updatedAt = updatedAt
        self.reason = reason
        self.isUnread = isUnread
        self.actions = actions
        self.groupIDs = groupIDs
    }

    static func newestFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.updatedAt != rhs.updatedAt {
            return lhs.updatedAt > rhs.updatedAt
        }
        return lhs.id.sortsBefore(rhs.id)
    }
}

public struct UnreadSummary: Equatable, Sendable {
    public private(set) var total = 0
    public private(set) var mentions = 0
    public private(set) var reviewRequests = 0

    mutating func adjust(_ count: Int, for reason: NotificationReason) {
        total += count
        switch reason {
        case .mention: mentions += count
        case .reviewRequested: reviewRequests += count
        case .other: break
        }
    }

    mutating func add(_ summary: Self) {
        total += summary.total
        mentions += summary.mentions
        reviewRequests += summary.reviewRequests
    }
}
