import Foundation
import OobloCore
import Testing

@Test func ruleValidationDoesNotWidenScope() throws {
    let account = StubProvider.account("1")
    let item = StubProvider.item("thread", account: account)
    let activity = NotificationActivity(account: account, notification: item)
    let provider = StubProvider.grouped
    var rule = IntegrationRule(name: "test", account: account.id, destination: IntegrationDestination())
    for (operation, text) in [
        ("equals", item.title), ("starts_with", "Shared"), ("contains", "pull"), ("ends_with", "request"),
    ] {
        rule.filters = [IntegrationFilter(field: "title", operation: operation, values: ["never", text])]
        #expect(IntegrationMatcher(rule: rule, provider: provider).matches(item))
    }
    #expect(!IntegrationMatcher(rule: rule, provider: nil).matches(item))
    let other = StubProvider.account("1", provider: StubProvider.ungrouped)
    #expect(!IntegrationMatcher(rule: rule, provider: provider).matches(StubProvider.item("thread", account: other)))
    let valid = rule
    rule.id = "another"
    func routes(_ rule: IntegrationRule) -> [IntegrationRule] {
        IntegrationRouter(rules: [valid, rule], providers: [provider]).destinations(for: activity)
    }
    #expect(routes(rule) == [valid, rule])
    rule.enabled = false
    #expect(routes(rule) == [valid])
    rule.enabled = true
    rule.eventVersion = 2
    #expect(routes(rule) == [valid])
    rule.eventVersion = 1
    for filter in [
        IntegrationFilter(field: "title", operation: "regex", values: [".*"]),
        IntegrationFilter(field: "unknown", operation: "equals", values: ["x"]),
        IntegrationFilter(field: "title", operation: "contains", values: [""]),
    ] {
        rule.filters = [filter]
        #expect(IntegrationMatcher(rule: rule, provider: provider).problem != nil)
        #expect(routes(rule) == [valid])
    }
}
