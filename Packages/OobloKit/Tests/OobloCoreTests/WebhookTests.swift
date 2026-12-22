import Foundation
import Testing

@testable import OobloCore

private struct SampleMetadata: ActivityMetadata {
    let subject: String? = "example/probe/pull/742"
    let attributes = ["reference": "742", "subject_type": "PullRequest"]
}

private let account = StubProvider.account("123")
private func event() -> NotificationActivity {
    let item = InboxNotification(
        id: NotificationID(accountID: account.id, remoteID: "thread"), title: "Test",
        activityMetadata: SampleMetadata(), updatedAt: Date(timeIntervalSince1970: 123),
        reason: .mention, isUnread: true)
    return NotificationActivity(account: account, notification: item)
}

private func rule(_ id: String) -> IntegrationRule {
    IntegrationRule(id: id, name: "Rule", account: account.id, destination: IntegrationDestination(endpoint: id))
}

@Test func structuredRequestContainsOnlyActivityAndDestinationAuthentication() throws {
    let activity = event()
    let body = try CloudEvent.encode(activity)
    let endpoint = try WebhookEndpoint(address: "https://example.invalid/secret", bearerToken: "test-token")
    let request = endpoint.request(body: body)
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/cloudevents+json")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    #expect(request.httpBody == body)
    let raw = try #require(String(data: body, encoding: .utf8))
    #expect(!raw.contains("secret") && !raw.contains("test-token"))
    let envelope = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(envelope["specversion"] as? String == "1.0")
    #expect(envelope["source"] as? String == "urn:ooblo:grouped:account-123")
    #expect(envelope["type"] as? String == "io.github.ddupg.ooblo.notification.activity.v1")
    #expect(envelope["subject"] as? String == "example/probe/pull/742")
    #expect(envelope["id"] as? String == activity.id.uuidString)
    let payload = try #require(envelope["data"] as? [String: Any])
    #expect(payload["attributes"] as? [String: String] == SampleMetadata().attributes)
    #expect((payload["notification"] as? [String: String])?["id"] == "thread")
}

@Test func restrictWebhookAddressesAndHeaders() throws {
    for url in ["http://example.org", "http://127.0.0.1.example.org", "https://user:pass@host", "file:///tmp/a"] {
        #expect(throws: WebhookError.self) { try WebhookEndpoint(address: url) }
    }
    for local in ["http://127.0.0.1:3000", "http://[::1]", "http://localhost"] {
        _ = try WebhookEndpoint(address: local)
    }
    #expect(throws: WebhookError.self) { try WebhookEndpoint(address: "https://host", bearerToken: "a\nb") }
}

private actor Capture {
    var attempts: [String: [Data]] = [:]
    func send(_ id: String, body: Data) throws -> WebhookResponse {
        attempts[id, default: []].append(body)
        switch id {
        case "retry" where attempts[id]?.count == 1: return WebhookResponse(status: 503)
        case "timeout": throw URLError(.timedOut)
        case "reject": return WebhookResponse(status: 400)
        case "limited": return WebhookResponse(status: 429, retryAfter: "42")
        default: return WebhookResponse(status: 202)
        }
    }
}

private func until(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !condition() {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(2))
    }
}

@Test func retriesOnlyTheAffectedDestination() async throws {
    let capture = Capture()
    let delivery = WebhookDelivery(
        capacity: 8, concurrency: 2, send: { try await capture.send($0, body: $1) }, sleep: { _ in })
    let rules = ["ok", "retry", "timeout", "reject", "limited"].map(rule)
    delivery.configure(rules: rules, providers: [StubProvider.grouped])
    let activity = event()
    delivery.receive(activity)
    try await until { delivery.outstanding == 0 }
    let attempts = await capture.attempts
    #expect(attempts.mapValues(\.count) == ["ok": 1, "retry": 2, "timeout": 3, "reject": 1, "limited": 1])
    #expect(Set(attempts.values.flatMap { $0 }).count == 1)
    #expect(delivery.records.count == rules.count)
    #expect(delivery.records.allSatisfy { $0.eventID == activity.id })
    #expect(delivery.records.filter { $0.result == .accepted(202) }.count == 2)
    let date = WebhookResponse(status: 429, retryAfter: "Thu, 01 Jan 1970 00:00:04 GMT")
    #expect(date.delay(at: Date(timeIntervalSince1970: 0), fallback: 1) == 4)
    #expect(WebhookResponse(status: 429, retryAfter: "3").delay(at: .now, fallback: 1) == 3)
}

@Test(arguments: [true, false])
func boundedQueueAndCancellation(removeAccount: Bool) async throws {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let delivery = WebhookDelivery(
        capacity: 4, concurrency: 1,
        send: { _, _ in
            WebhookResponse(status: 500)
        },
        sleep: { _ in
            signal.yield()
            try await Task.sleep(for: .seconds(10))
        })
    var subscription = started.makeAsyncIterator()
    var target = rule("retry")
    delivery.configure(rules: [target], providers: [StubProvider.grouped])
    delivery.receive(event())
    _ = await subscription.next()
    for _ in 0..<100 { delivery.receive(event()) }
    #expect(delivery.outstanding == 4)
    #expect(delivery.records.count == 64)
    #expect(delivery.records.allSatisfy { $0.result == .overflow })
    if removeAccount {
        delivery.cancel(for: account.id)
    } else {
        target.enabled = false
        delivery.configure(rules: [target], providers: [StubProvider.grouped])
    }
    try await until { delivery.outstanding == 0 }
    #expect(delivery.records.allSatisfy { $0.result == .overflow })
}
