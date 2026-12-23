import Foundation
import OobloCore
import Testing

@testable import OobloGitHub

private func configuration() throws -> Configuration {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("examples/integrations.json")
    return try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: url))
}

@Test func integrationConfigurationRoundTrip() throws {
    var config = try configuration()
    #expect(config.notificationsEnabled)
    let rule = try #require(config.integrations.first)
    #expect(rule.scope.account == "12345678")
    config.integrations[0].filters.append(IntegrationFilter(field: "retired", operation: "old", values: ["v"]))
    let encoded = try JSONEncoder().encode(config)
    #expect(try JSONDecoder().decode(Configuration.self, from: encoded) == config)
    config.integrations.append(rule)
    let duplicate = try JSONEncoder().encode(config)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(Configuration.self, from: duplicate) }
}

@Test func githubFiltersUseRawActivityFields() throws {
    let provider = GitHubSession.definition
    var rule = try #require(configuration().integrations.first)
    func matches(_ reason: String, account: String = "12345678", reference: String? = "742") -> Bool {
        let owner = NotificationAccount(id: AccountID(providerID: provider.id, stableID: account), name: "Renamed")
        let metadata = GitHubActivityMetadata(
            repository: "example/probe", subjectType: "PullRequest", reason: reason,
            reference: reference, destination: nil, authorEndpoint: nil)
        let item = InboxNotification(
            id: NotificationID(accountID: owner.id, remoteID: "thread"), title: "Activity",
            activityMetadata: metadata, updatedAt: .now, reason: .mention, isUnread: false)
        let router = IntegrationRouter(rules: [rule], providers: [provider])
        return router.destinations(for: NotificationActivity(account: owner, notification: item)) == [rule]
    }
    #expect(matches("team_mention"))
    #expect(matches("manual"))
    #expect(!matches("subscribed"))
    #expect(!matches("author", account: "new"))
    rule.filters[1].values = ["mention"]
    rule.filters.append(IntegrationFilter(field: "repository", operation: "starts_with", values: ["example/"]))
    rule.filters.append(IntegrationFilter(field: "reference", operation: "equals", values: ["742"]))
    #expect(matches("mention"))
    #expect(!matches("team_mention"))
    #expect(!matches("mention", reference: nil))
    rule.filters[1].values.append("obsolete")
    #expect(!matches("mention"))
    #expect(IntegrationMatcher(rule: rule, provider: provider).problem != nil)
}
