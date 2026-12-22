import Foundation
import OobloCore
import Security

/// Webhook addresses are credentials. They never share a Keychain service with provider tokens.
actor WebhookSecrets {
    private struct Secret: Codable {
        let address: String
        let bearer: String?
    }

    private let service: String

    init(service: String = "io.github.ddupg.Ooblo.webhooks") { self.service = service }

    private func query(_ id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: id,
        ]
    }

    func load(_ id: String) throws -> WebhookEndpoint {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
            let data = result as? Data, let secret = try? JSONDecoder().decode(Secret.self, from: data)
        else { throw WebhookError.missingCredential }
        return try WebhookEndpoint(address: secret.address, bearerToken: secret.bearer)
    }

    /// Write a fresh reference so a failed configuration save can be rolled back.
    func insert(_ endpoint: WebhookEndpoint, id: String) throws {
        let secret = Secret(address: endpoint.url.absoluteString, bearer: endpoint.bearerToken)
        var request = query(id)
        request[kSecValueData as String] = try JSONEncoder().encode(secret)
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else { throw WebhookError.missingCredential }
    }

    func remove(_ id: String) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw WebhookError.missingCredential }
    }
}

final class WebhookClient: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    static func post(to endpoint: WebhookEndpoint, body: Data) async throws -> WebhookResponse {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 15
        let session = URLSession(configuration: configuration, delegate: WebhookClient(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try Task.checkCancellation()
        let (_, response) = try await session.bytes(for: endpoint.request(body: body))
        guard let http = response as? HTTPURLResponse else { throw WebhookError.invalidResponse }
        return WebhookResponse(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
    }
}
