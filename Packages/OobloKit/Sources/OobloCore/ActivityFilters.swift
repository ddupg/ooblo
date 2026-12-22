import Foundation

public enum FilterOperator: String, CaseIterable, Sendable {
    case equals, contains
    case startsWith = "starts_with"
    case endsWith = "ends_with"
    case oneOf = "in"

    func accepts(_ value: String, choices: [String]) -> Bool {
        choices.contains { choice in
            switch self {
            case .equals, .oneOf: value == choice
            case .contains: value.contains(choice)
            case .startsWith: value.hasPrefix(choice)
            case .endsWith: value.hasSuffix(choice)
            }
        }
    }
}

/// A field declares both its UI choices and the provider's local lookup.
public struct ActivityField: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let choices: [String]
    public var operators: [FilterOperator] {
        choices.isEmpty ? [.equals, .contains, .startsWith, .endsWith] : [.oneOf]
    }

    private let value: @Sendable (InboxNotification) -> String?

    public init(
        id: String, name: String, choices: [String] = [],
        value: @escaping @Sendable (InboxNotification) -> String?
    ) {
        self.id = id
        self.name = name
        self.choices = choices
        self.value = value
    }

    fileprivate func predicate(_ filter: IntegrationFilter) -> (@Sendable (InboxNotification) -> Bool)? {
        guard let operation = FilterOperator(rawValue: filter.operation), operators.contains(operation),
            !filter.values.isEmpty,
            filter.values.allSatisfy({ !$0.isEmpty && (choices.isEmpty || choices.contains($0)) })
        else { return nil }
        return { item in
            guard let text = value(item) else { return false }
            return operation.accepts(text, choices: filter.values)
        }
    }

    static let title = ActivityField(id: "title", name: "Title") { $0.title }
}

/// Resolve dynamic fields once per configuration change. Invalid rules never match, even in previews.
public struct IntegrationMatcher: Sendable {
    public let rule: IntegrationRule
    public private(set) var problem: String?
    private var predicates: [@Sendable (InboxNotification) -> Bool] = []

    public init(rule: IntegrationRule, provider: ProviderDefinition?) {
        self.rule = rule
        guard let provider, provider.id == rule.scope.accountID.providerID else {
            problem = "Provider unavailable."
            return
        }
        guard rule.eventVersion == 1, rule.destination.type == "webhook" else {
            problem = "Unsupported destination or event version."
            return
        }
        for filter in rule.filters {
            guard let field = provider.activityFields.first(where: { $0.id == filter.field }),
                let predicate = field.predicate(filter)
            else {
                problem = "Unsupported field, operator or value for \(filter.field)."
                return
            }
            if field.id == ActivityField.title.id {
                predicates.insert(predicate, at: 0)
            } else {
                predicates.append(predicate)
            }
        }
    }

    /// Preview only the account snapshot. No presentation, sorting or delivery is needed.
    public func count(in store: NotificationStore) -> Int {
        guard problem == nil, let snapshot = store.snapshot(for: rule.scope.accountID) else { return 0 }
        return snapshot.notifications.values.reduce(into: 0) { count, item in
            if matches(item) { count += 1 }
        }
    }

    public func matches(_ item: InboxNotification) -> Bool {
        problem == nil && item.id.accountID == rule.scope.accountID && predicates.allSatisfy { $0(item) }
    }
}

public struct IntegrationRouter: Sendable {
    private let routes: [AccountID: [IntegrationMatcher]]

    public init(rules: [IntegrationRule], providers: [ProviderDefinition]) {
        let active = rules.filter(\.enabled).map { rule in
            IntegrationMatcher(rule: rule, provider: providers.first { $0.id == rule.scope.accountID.providerID })
        }
        routes = Dictionary(grouping: active.filter { $0.problem == nil }, by: { $0.rule.scope.accountID })
    }

    public func destinations(for activity: NotificationActivity) -> [IntegrationRule] {
        routes[activity.account.id]?.compactMap { $0.matches(activity.notification) ? $0.rule : nil } ?? []
    }
}
