import Foundation

public enum WebhookError: Error, Sendable {
    case invalidEndpoint, invalidResponse, missingCredential
}

public struct WebhookEndpoint: Sendable {
    public let url: URL
    public let bearerToken: String?

    public init(address: String, bearerToken: String? = nil) throws {
        guard let url = URL(string: address, encodingInvalidCharacters: false),
            let host = url.host(percentEncoded: true)?.lowercased(), !host.isEmpty,
            url.user == nil, url.password == nil, url.fragment == nil,
            url.scheme?.lowercased() == "https"
                || (url.scheme?.lowercased() == "http" && ["127.0.0.1", "::1", "[::1]", "localhost"].contains(host)),
            bearerToken?.utf8.allSatisfy({ (33...126).contains($0) }) ?? true
        else { throw WebhookError.invalidEndpoint }
        self.url = url
        self.bearerToken = bearerToken == "" ? nil : bearerToken
    }

    public func request(body: Data) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/cloudevents+json", forHTTPHeaderField: "Content-Type")
        if let bearerToken { request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization") }
        request.httpBody = body
        return request
    }
}

public enum CloudEvent {
    public static func encode(_ activity: NotificationActivity) throws -> Data {
        let item = activity.notification
        let account = activity.account
        let provider = account.id.providerID.rawValue
        let time = ISO8601DateFormatter().string(from: item.updatedAt)
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let namespace = provider.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        let identity = account.id.stableID.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        var notification = ["id": item.id.remoteID, "title": item.title, "updated_at": time]
        // Deferred links are API endpoints, not public destinations.
        switch item.link {
        case .direct(let url), .inbox(let url): notification["url"] = url.absoluteString
        default: break
        }
        let payload: [String: Any] = [
            "provider": provider, "account": account.name, "notification": notification,
            "attributes": item.activityMetadata?.attributes ?? [:],
        ]
        var event: [String: Any] = [
            "specversion": "1.0", "id": activity.id.uuidString,
            "source": "urn:ooblo:\(namespace):account-\(identity)",
            "type": "io.github.ddupg.ooblo.notification.activity.v1",
            "time": time, "datacontenttype": "application/json", "data": payload,
        ]
        event["subject"] = item.activityMetadata?.subject
        return try JSONSerialization.data(withJSONObject: event, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

public struct WebhookResponse: Sendable {
    public let status: Int
    public let retryAfter: String?

    public init(status: Int, retryAfter: String? = nil) {
        self.status = status
        self.retryAfter = retryAfter
    }

    func delay(at now: Date, fallback: Double) -> Double? {
        guard status == 429 || (500...599).contains(status) else { return nil }
        guard let header = retryAfter?.trimmingCharacters(in: .whitespaces) else { return fallback }
        if let seconds = Double(header), seconds.isFinite, seconds >= 0 { return max(fallback, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        guard let date = formatter.date(from: header) else { return nil }
        return max(fallback, date.timeIntervalSince(now))
    }
}
