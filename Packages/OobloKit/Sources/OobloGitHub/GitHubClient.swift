import Foundation
import OobloCore

public enum GitHubError: Error, Equatable {
    case missingNotificationsScope
    case invalidResponse
    case invalidPagination
    case invalidThreadID
    case httpStatus(Int)
}

actor GitHubClient {
    static let origin = URL(string: "https://api.github.com")!

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    // Enforce limits between pages or writes if a concurrent request received a throttle.
    private var resumeAt: Date?
    private let token: String
    private let transport: Transport

    init(token: String, transport: @escaping Transport) {
        self.token = token
        self.transport = transport
    }

    func request(
        _ url: URL, method: String = "GET", validator: String? = nil, body: Data? = nil, accepting: Set<Int>
    ) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        if let resumeAt, Date() < resumeAt { throw ProviderSessionError.rateLimited(retryAt: resumeAt) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2026-03-10", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue(validator, forHTTPHeaderField: "If-Modified-Since")

        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await transport(request)
        try Task.checkCancellation()
        let status = response.statusCode
        if accepting.contains(status) { return (data, response) }
        if status == 401 { throw ProviderSessionError.authenticationRequired }
        if status == 429 || status == 403 {
            let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
            let exhausted = response.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0"
            let rateLimitMessage = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.message
            let secondary = rateLimitMessage?.localizedCaseInsensitiveContains("rate limit") == true
            if status == 429 || retryAfter != nil || exhausted || secondary {
                let retryAt =
                    retryAfter.flatMap { $0 >= 0 ? Date().addingTimeInterval(TimeInterval($0)) : nil }
                    ?? (exhausted
                        ? response.value(forHTTPHeaderField: "X-RateLimit-Reset")
                            .flatMap(Int64.init).map { Date(timeIntervalSince1970: TimeInterval($0)) }
                        : nil)
                let deadline = retryAt ?? Date().addingTimeInterval(60)
                resumeAt = max(resumeAt ?? deadline, deadline)
                throw ProviderSessionError.rateLimited(retryAt: retryAt)
            }
        }
        throw GitHubError.httpStatus(status)
    }

    private struct ErrorBody: Decodable {
        let message: String
    }

    static func transport(using session: URLSession) -> Transport {
        { request in
            let (data, response) = try await session.data(for: request, delegate: NoRedirects())
            guard let response = response as? HTTPURLResponse else { throw GitHubError.invalidResponse }
            return (data, response)
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest
        ) async -> URLRequest? {
            nil
        }
    }
}
