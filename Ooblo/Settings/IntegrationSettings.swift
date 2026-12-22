import Foundation
import OobloCore

@MainActor
final class IntegrationSettings {
    let preferences: Preferences
    let providers: [TokenProvider]
    let delivery: WebhookDelivery
    private let coordinator: NotificationCoordinator
    private let secrets: WebhookSecrets

    init(
        preferences: Preferences, providers: [TokenProvider], coordinator: NotificationCoordinator,
        secrets: WebhookSecrets, delivery: WebhookDelivery
    ) {
        self.preferences = preferences
        self.providers = providers
        self.coordinator = coordinator
        self.secrets = secrets
        self.delivery = delivery
    }

    var rules: [IntegrationRule] { preferences.value.integrations }

    func apply() async {
        delivery.configure(rules: rules, providers: providers.map(\.definition))
        await coordinator.setActivitySink(rules.contains(where: \.enabled) ? delivery : nil)
    }

    func preview(_ matcher: IntegrationMatcher) async -> Int {
        matcher.count(in: await coordinator.snapshot())
    }

    func test(provider: TokenProvider, draft: IntegrationRule, endpoint: WebhookEndpoint?) async throws -> Int {
        guard let sample = provider.sample else { throw WebhookError.invalidResponse }
        let target: WebhookEndpoint
        if let endpoint { target = endpoint } else { target = try await secrets.load(draft.destination.endpoint) }
        return try await WebhookClient.post(to: target, body: CloudEvent.encode(sample())).status
    }

    func save(_ rule: IntegrationRule, endpoint: WebhookEndpoint?) async throws {
        var next = rule
        let old = rules.first { $0.id == rule.id }
        if let endpoint {
            next.destination = IntegrationDestination()
            try await secrets.insert(endpoint, id: next.destination.endpoint)
        } else if old?.destination != next.destination {
            throw WebhookError.missingCredential
        }
        let saved = preferences.update { config in
            if let index = config.integrations.firstIndex(where: { $0.id == next.id }) {
                config.integrations[index] = next
            } else {
                config.integrations.append(next)
            }
        }
        guard saved else {
            if endpoint != nil { try await secrets.remove(next.destination.endpoint) }
            throw CocoaError(.fileWriteUnknown)
        }
        await apply()
        if let old { try await removeUnused(old.destination) }
    }

    func delete(_ rule: IntegrationRule) async throws {
        guard preferences.update({ $0.integrations.removeAll { $0.id == rule.id } }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        await apply()
        try await removeUnused(rule.destination)
    }

    private func removeUnused(_ destination: IntegrationDestination) async throws {
        let used = rules.contains { $0.destination.endpoint == destination.endpoint }
        if destination.type == "webhook" && !used {
            try await secrets.remove(destination.endpoint)
        }
    }
}
