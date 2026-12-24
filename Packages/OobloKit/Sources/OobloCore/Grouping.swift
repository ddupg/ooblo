import Foundation

public enum InboxScope: Hashable, Sendable {
    case all
    case provider(ProviderID)
    case account(AccountID)

    public func contains(_ id: AccountID) -> Bool {
        switch self {
        case .all: true
        case .provider(let provider): id.providerID == provider
        case .account(let account): id == account
        }
    }
}

public struct GroupingDefinition: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let icon: String?
    public let isDefault: Bool
    /// The session can apply a full group of this dimension or enumerate it completely.
    public let supportsScopedMarkRead: Bool

    public init(
        id: String, name: String, icon: String? = nil, isDefault: Bool = false, supportsScopedMarkRead: Bool = false
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.isDefault = isDefault
        self.supportsScopedMarkRead = supportsScopedMarkRead
    }
}

public struct GroupDescriptor: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let icon: String?
    public let url: URL?

    public init(id: String, title: String, subtitle: String? = nil, icon: String? = nil, url: URL? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.url = url
    }
}

public enum GroupingMode: Hashable, Sendable {
    case `default`
    case account
    case provider
    case timeline
    case dimension(provider: ProviderID, id: GroupingDefinition.ID)
}

public struct NotificationGroup: Identifiable, Sendable {
    public enum Identity: Hashable, Sendable {
        case account(AccountID)
        case provider(ProviderID)
        case timeline(InboxScope)
        case dimension(account: AccountID, dimension: GroupingDefinition.ID, group: GroupDescriptor.ID)
        case ungrouped(account: AccountID, dimension: GroupingDefinition.ID)
    }

    public let id: Identity
    public let descriptor: GroupDescriptor?
    public let notificationIDs: [NotificationID]
    public let hasReadStatus: Bool
    public let canMarkRead: Bool
    public let unreadCount: Int
    public let latestUpdate: Date
}

public struct InboxPresentation: Sendable {
    public let availableModes: [GroupingMode]
    public let mode: GroupingMode
    public let groups: [NotificationGroup]
    public var canMarkRead: Bool { groups.contains(where: \.canMarkRead) }
}
