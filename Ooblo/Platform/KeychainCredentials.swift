import Foundation
import OobloCore
import Security

protocol CredentialStore: Sendable {
    func accounts() async throws -> [NotificationAccount]
    func token(for account: AccountID) async throws -> String
    func save(_ token: String, for account: NotificationAccount) async throws
    func remove(_ account: AccountID) async throws
}

enum CredentialError: Error, Equatable {
    case keychain(OSStatus)
    case invalidItem
}

/// Keep synchronous Security calls serialized and off the UI actor.
actor KeychainCredentials: CredentialStore {
    let service: String
    let providerID: ProviderID

    init(service: String, providerID: ProviderID) {
        self.service = service
        self.providerID = providerID
    }

    func accounts() throws -> [NotificationAccount] {
        var query = query()
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let items = result as? [[String: Any]] else { throw CredentialError.invalidItem }
        return try items.map { item in
            guard let id = item[kSecAttrAccount as String] as? String,
                let name = item[kSecAttrLabel as String] as? String
            else { throw CredentialError.invalidItem }
            return NotificationAccount(id: AccountID(providerID: providerID, stableID: id), name: name)
        }
    }

    func token(for account: AccountID) throws -> String {
        var query = try query(for: account)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        try check(SecItemCopyMatching(query as CFDictionary, &result))
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
            throw CredentialError.invalidItem
        }
        return token
    }

    func save(_ token: String, for account: NotificationAccount) throws {
        let query = try query(for: account.id)
        let values: [String: Any] = [
            kSecValueData as String: Data(token.utf8),
            kSecAttrLabel as String: account.name,
        ]
        let updated = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if updated == errSecItemNotFound {
            let item = query.merging(values, uniquingKeysWith: { _, new in new })
            let added = SecItemAdd(item as CFDictionary, nil)
            if added == errSecDuplicateItem {
                try check(SecItemUpdate(query as CFDictionary, values as CFDictionary))
            } else {
                try check(added)
            }
        } else {
            try check(updated)
        }
    }

    func remove(_ account: AccountID) throws {
        let status = SecItemDelete(try query(for: account) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
    }

    private func query(for account: AccountID) throws -> [String: Any] {
        guard account.providerID == providerID else { throw ProviderSessionError.wrongAccount }
        return query().merging([kSecAttrAccount as String: account.stableID], uniquingKeysWith: { _, new in new })
    }

    private func check(_ status: OSStatus) throws {
        guard status == errSecSuccess else { throw CredentialError.keychain(status) }
    }
}
