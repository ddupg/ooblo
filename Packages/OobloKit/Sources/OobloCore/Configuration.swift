import Foundation

/// The on-disk contract is independent of the in-memory ID and dictionary encodings.
public struct Configuration: Codable, Equatable, Sendable {
    public var integrations: [IntegrationRule] = []
    public var notificationsEnabled = false
    public var readVisibility = InboxReadVisibility()

    public init() {}

    enum CodingKeys: String, CodingKey, CaseIterable {
        case version, notifications, providers, integrations
    }

    public init(from decoder: Decoder) throws {
        let version = try decoder.container(keyedBy: CodingKeys.self).decode(Int.self, forKey: .version)
        guard version == 1 else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: [CodingKeys.version],
                    debugDescription: "Unsupported configuration version \(version). Update Ooblo."))
        }
        let fields = try decoder.configurationFields(CodingKeys.self)
        if fields.contains(.notifications) {
            notificationsEnabled = try fields.decode(Alerts.self, forKey: .notifications).enabled
        }
        if fields.contains(.integrations) {
            integrations = try fields.decode([IntegrationRule].self, forKey: .integrations)
            guard Set(integrations.map(\.id)).count == integrations.count else {
                throw DecodingError.dataCorruptedError(
                    forKey: .integrations, in: fields, debugDescription: "Duplicate rule ID")
            }
        }
        if fields.contains(.providers) {
            for (name, settings) in try fields.decode([String: Provider].self, forKey: .providers) {
                guard !name.isEmpty else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .providers, in: fields, debugDescription: "Empty provider ID")
                }
                let provider = ProviderID(name)
                readVisibility.showReadByProvider[provider] = settings.showRead
                for (account, value) in settings.accounts {
                    readVisibility.showReadByAccount[AccountID(providerID: provider, stableID: account)] = value
                }
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(1, forKey: .version)
        if !integrations.isEmpty { try fields.encode(integrations, forKey: .integrations) }
        try fields.encode(Alerts(enabled: notificationsEnabled), forKey: .notifications)
        var providers: [String: Provider] = [:]
        for (provider, value) in readVisibility.showReadByProvider {
            providers[provider.rawValue] = Provider(showRead: value)
        }
        for (id, value) in readVisibility.showReadByAccount {
            providers[id.providerID.rawValue, default: Provider(showRead: nil)].accounts[id.stableID] = value
        }
        try fields.encode(providers, forKey: .providers)
    }
}

// Do not discard fields written by a newer build when saving preferences.
extension Decoder {
    func configurationFields<Key: CodingKey & CaseIterable>(_ type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        let keys = try container(keyedBy: ConfigurationKey.self).allKeys
        for key in keys where !Key.allCases.contains(where: { $0.stringValue == key.stringValue }) {
            throw DecodingError.dataCorrupted(
                .init(codingPath: codingPath + [key], debugDescription: "Unknown configuration field"))
        }
        return try container(keyedBy: type)
    }
}

private struct ConfigurationKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}

private struct Alerts: Codable {
    var enabled: Bool

    enum CodingKeys: String, CodingKey, CaseIterable { case enabled }

    init(enabled: Bool) { self.enabled = enabled }

    init(from decoder: Decoder) throws {
        let fields = try decoder.configurationFields(CodingKeys.self)
        enabled = try fields.decode(Bool.self, forKey: .enabled)
    }
}

private struct Provider: Codable {
    var showRead: Bool?
    var accounts: [String: Bool]

    enum CodingKeys: String, CodingKey, CaseIterable {
        case showRead = "show_read"
        case accounts = "show_read_by_account"
    }

    init(showRead: Bool?, accounts: [String: Bool] = [:]) {
        self.showRead = showRead
        self.accounts = accounts
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.configurationFields(CodingKeys.self)
        showRead = try fields.contains(.showRead) ? fields.decode(Bool.self, forKey: .showRead) : nil
        accounts = try fields.contains(.accounts) ? fields.decode([String: Bool].self, forKey: .accounts) : [:]
        if accounts.keys.contains("") {
            throw DecodingError.dataCorruptedError(
                forKey: .accounts, in: fields, debugDescription: "Empty account ID")
        }
    }
}
