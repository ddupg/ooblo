import OobloCore
import SwiftUI

struct IntegrationsView: View {
    let model: IntegrationSettings
    let accounts: [NotificationAccount]
    let connectAccount: () -> Void
    @State private var editor: IntegrationRule?
    @State private var removal: IntegrationRule?
    @State private var records: [DeliveryRecord] = []
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsGroup(title: "Webhooks") {
                ForEach(model.rules) { rule in
                    row(rule)
                    Divider()
                }
                if model.rules.isEmpty {
                    Text(
                        "Send new inbox activity to a webhook. Choose an account, filter events and set a destination."
                    )
                    .foregroundStyle(.secondary)
                }
                if accounts.isEmpty {
                    Button("Connect an account", systemImage: "person.badge.plus", action: connectAccount)
                        .buttonStyle(.borderedProminent)
                } else if accounts.count == 1, let only = accounts.first {
                    Button("Add Webhook…", systemImage: "plus") { create(for: only) }
                        .buttonStyle(.borderedProminent)
                } else {
                    Menu("Add Webhook…", systemImage: "plus") {
                        ForEach(model.providers) { provider in
                            let group = accounts.forProvider(provider.id)
                            if !group.isEmpty {
                                Section(provider.definition.name) {
                                    ForEach(group) { account in
                                        Button(accounts.label(for: account)) { create(for: account) }
                                    }
                                }
                            }
                        }
                    }.fixedSize()
                }
            }
            if let error = problem { Text(error).foregroundStyle(.red) }
            if !records.isEmpty {
                let names = Dictionary(uniqueKeysWithValues: model.rules.map { ($0.id, $0.name) })
                let recent = records.reversed().compactMap { record in
                    names[record.ruleID].map { (record: record, name: $0) }
                }
                if !recent.isEmpty {
                    SettingsGroup(title: "Recent deliveries on this Mac") {
                        ForEach(recent, id: \.record.id) { record, name in
                            LabeledContent(name) {
                                Text(
                                    "\(record.summary) · \(record.attempts) \(record.attempts == 1 ? "attempt" : "attempts")"
                                )
                                Text(record.time, style: .time)
                            }
                        }
                    }
                }
            }
        }
        .disabled(busy)
        .task {
            for await _ in model.delivery.changes() { records = model.delivery.records }
        }
        .sheet(item: $editor) { rule in
            IntegrationEditor(model: model, accounts: accounts, rule: rule)
        }
        .confirmationDialog(
            "Delete integration?",
            isPresented: Binding(
                get: { removal != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible, presenting: removal
        ) { rule in
            Button("Delete \(rule.name)", role: .destructive) { perform { try await model.delete(rule) } }
        } message: { rule in
            Text("Pending deliveries for this rule on \(sourceLabel(for: rule.scope)) will stop.")
        }
    }

    private func create(for account: NotificationAccount) {
        editor = IntegrationRule(name: "", account: account.id, destination: IntegrationDestination())
    }

    private func sourceLabel(for scope: IntegrationScope) -> String {
        let provider = model.providers.first { $0.id == scope.accountID.providerID }
        let owner = accounts.first { $0.id == scope.accountID }.map { accounts.label(for: $0) }
        return "\(provider?.definition.name ?? scope.provider) / \(owner ?? scope.account)"
    }

    private func row(_ rule: IntegrationRule) -> some View {
        let account = accounts.first { $0.id == rule.scope.accountID }
        let provider = model.providers.first { $0.id == rule.scope.accountID.providerID }
        let matcher = IntegrationMatcher(rule: rule, provider: provider?.definition)
        let status = matcher.problem ?? (account == nil ? "Account unavailable." : nil)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(rule.name).fontWeight(.medium)
                Text("\(sourceLabel(for: rule.scope)) · \(rule.filters.count) filters")
                    .font(.caption).foregroundStyle(.secondary)
                if let status { Text("Paused · \(status)").font(.caption).foregroundStyle(.orange) }
                if let last = records.last(where: { $0.ruleID == rule.id }) {
                    Text("\(last.summary) · \(last.time.formatted())").font(.caption)
                }
            }
            Spacer()
            Button("Edit…") { editor = rule }
            Button("Delete", systemImage: "trash", role: .destructive) { removal = rule }.labelStyle(.iconOnly)
            Toggle(
                "Enable \(rule.name)",
                isOn: Binding(
                    get: { rule.enabled },
                    set: { value in
                        var next = rule
                        next.enabled = value
                        perform { try await model.save(next, endpoint: nil) }
                    })
            ).labelsHidden().toggleStyle(.switch).disabled(status != nil && !rule.enabled)
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do { try await operation() } catch { problem = "Could not update the configuration or Keychain." }
        }
    }
}

extension DeliveryRecord {
    var summary: String {
        switch result {
        case .accepted(let status): "Accepted (HTTP \(status))"
        case .rejected(let status): "Failed (HTTP \(status))"
        case .credential: "Credential unavailable"
        case .unavailable: "Delivery failed"
        case .overflow: "Dropped · queue full"
        }
    }
}
