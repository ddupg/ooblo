import OobloCore
import SwiftUI

struct IntegrationsView: View {
    let model: IntegrationSettings
    let accounts: [NotificationAccount]
    @State private var editor: IntegrationRule?
    @State private var removal: IntegrationRule?
    @State private var records: [DeliveryRecord] = []
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section {
                ForEach(model.rules) { rule in row(rule) }
                if model.rules.isEmpty {
                    Text("Forward new activity from a selected account to a webhook.").foregroundStyle(.secondary)
                }
                Button("Add Integration…", systemImage: "plus") {
                    guard let account = accounts.first else { return }
                    editor = IntegrationRule(name: "", account: account.id, destination: IntegrationDestination())
                }
                .disabled(accounts.isEmpty)
                if accounts.isEmpty { Text("Connect an account in General first.").foregroundStyle(.secondary) }
            } header: {
                Text("Integrations")
            }
            if let error = model.preferences.problem ?? problem { Text(error).foregroundStyle(.red) }
            if !records.isEmpty {
                Section("Recent deliveries on this Mac") {
                    ForEach(records.reversed()) { record in
                        if let rule = model.rules.first(where: { $0.id == record.ruleID }) {
                            LabeledContent(rule.name) {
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
        .formStyle(.grouped)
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
        } message: { _ in
            Text("Pending deliveries for this rule will stop.")
        }
    }

    private func row(_ rule: IntegrationRule) -> some View {
        let account = accounts.first { $0.id == rule.scope.accountID }
        let provider = model.providers.first { $0.id == rule.scope.accountID.providerID }
        let matcher = IntegrationMatcher(rule: rule, provider: provider?.definition)
        let status = matcher.problem ?? (account == nil ? "Account unavailable." : nil)
        return HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(rule.name).fontWeight(.medium)
                Text(
                    "\(provider?.definition.name ?? rule.scope.provider) / \(account?.name ?? rule.scope.account) · Webhook · \(rule.filters.count) filters"
                )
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
