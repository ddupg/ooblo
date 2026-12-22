import Foundation
import OobloCore
import OobloGitHub
import Testing

@Test func integrationForwardsOnlyNewPRActivityFromSelectedAccount() async throws {
    let selected = IntegrationFixture("work")
    let other = IntegrationFixture("personal")
    let coordinator = NotificationCoordinator()
    let queue = WebhookDelivery { endpoint, data in
        #expect(endpoint == "test-hook")
        let event = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(event["source"] as? String == "urn:ooblo:github:account-work")
        #expect(event["subject"] as? String == "example/probe/pull/742")
        return WebhookResponse(status: 202)
    }
    let providers = [GitHubSession.definition]
    queue.configure(rules: [selected.rule], providers: providers)
    await coordinator.setActivitySink(queue)
    await coordinator.register(selected)
    await coordinator.register(other)
    let deadline = ContinuousClock.now + .seconds(4)
    while await selected.syncs < 3 || queue.records.isEmpty {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    while await other.syncs < 3 {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(await coordinator.overview().unread.total == 4)
    let matcher = IntegrationMatcher(rule: selected.rule, provider: selected.provider)
    #expect(matcher.count(in: await coordinator.snapshot()) == 1)
    #expect(queue.records.map(\.result) == [.accepted(202)])
    let sample = GitHubSession.exampleActivity()
    #expect(sample.notification.activityMetadata?.attributes["reference"] == "742")
    #expect(sample.account.id != selected.account.id)
}
