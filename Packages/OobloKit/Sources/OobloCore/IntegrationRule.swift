import Foundation

public struct IntegrationRule: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var scope: IntegrationScope
    public var filters: [IntegrationFilter]
    public var destination: IntegrationDestination
    public var eventVersion: Int

    public init(
        id: String = UUID().uuidString, name: String, enabled: Bool = true, account: AccountID,
        filters: [IntegrationFilter] = [], destination: IntegrationDestination, eventVersion: Int = 1
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.scope = IntegrationScope(account)
        self.filters = filters
        self.destination = destination
        self.eventVersion = eventVersion
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case id, name, enabled, scope, filters, destination
        case eventVersion = "event_version"
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.configurationFields(CodingKeys.self)
        id = try fields.nonempty(.id)
        name = try fields.nonempty(.name)
        enabled = try fields.decode(Bool.self, forKey: .enabled)
        scope = try fields.decode(IntegrationScope.self, forKey: .scope)
        filters = try fields.decode([IntegrationFilter].self, forKey: .filters)
        destination = try fields.decode(IntegrationDestination.self, forKey: .destination)
        eventVersion = try fields.decode(Int.self, forKey: .eventVersion)
    }
}

public struct IntegrationScope: Codable, Equatable, Sendable {
    public let provider: String
    public let account: String
    public var accountID: AccountID { AccountID(providerID: ProviderID(provider), stableID: account) }

    public init(_ id: AccountID) {
        provider = id.providerID.rawValue
        account = id.stableID
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case provider, account }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.configurationFields(CodingKeys.self)
        provider = try fields.nonempty(.provider)
        account = try fields.nonempty(.account)
    }
}

public struct IntegrationDestination: Codable, Equatable, Sendable {
    public let type: String
    public let endpoint: String

    public init(endpoint: String = UUID().uuidString) {
        type = "webhook"
        self.endpoint = endpoint
    }

    enum CodingKeys: String, CodingKey, CaseIterable { case type, endpoint }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.configurationFields(CodingKeys.self)
        type = try fields.nonempty(.type)
        endpoint = try fields.nonempty(.endpoint)
        guard endpoint.wholeMatch(of: /[A-Za-z0-9._-]+/) != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .endpoint, in: fields, debugDescription: "Expected a credential ID")
        }
    }
}

public struct IntegrationFilter: Codable, Equatable, Sendable {
    public var field: String
    public var operation: String
    public var values: [String]

    public init(field: String, operation: String, values: [String]) {
        self.field = field
        self.operation = operation
        self.values = values
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case field, values
        case operation = "operator"
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.configurationFields(CodingKeys.self)
        field = try fields.nonempty(.field)
        operation = try fields.nonempty(.operation)
        values = try fields.decode([String].self, forKey: .values)
    }
}

extension KeyedDecodingContainer {
    fileprivate func nonempty(_ key: Key) throws -> String {
        let value = try decode(String.self, forKey: key)
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: self, debugDescription: "Expected a nonempty string")
        }
        return value
    }
}
