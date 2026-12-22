public struct InboxReadVisibility: Codable, Equatable, Sendable {
    public var showReadByProvider: [ProviderID: Bool] = [:]
    public var showReadByAccount: [AccountID: Bool] = [:]

    public init() {}

    public func showsRead(for account: AccountID) -> Bool {
        showReadByAccount[account] ?? showReadByProvider[account.providerID] ?? false
    }
}
