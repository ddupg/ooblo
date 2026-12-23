import OobloCore
import SwiftUI

struct IntegrationEditor: View {
    let model: IntegrationSettings
    let accounts: [NotificationAccount]
    @State var rule: IntegrationRule
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var bearer = ""
    @State private var replace = false
    @State private var confirming = false
    @State private var busy = false
    @State private var feedback: String?
    @State private var count = 0

    private struct Preview: Equatable {
        let scope: IntegrationScope
        let filters: [IntegrationFilter]
    }

    private var existing: Bool { model.rules.contains { $0.id == rule.id } }
    private var provider: TokenProvider? { model.providers.first { $0.id == rule.scope.accountID.providerID } }
    private var matcher: IntegrationMatcher { IntegrationMatcher(rule: rule, provider: provider?.definition) }
    private var endpoint: WebhookEndpoint? {
        guard replace || !existing else { return nil }
        return try? WebhookEndpoint(address: address, bearerToken: bearer)
    }
    private var hasTarget: Bool { (existing && !replace) || endpoint != nil }
    private var hasAccount: Bool { accounts.contains { $0.id == rule.scope.accountID } }

    var body: some View {
        VStack(spacing: 0) {
            Text(existing ? "Edit Webhook" : "New Webhook")
                .font(.title2.bold()).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 18)
            Form {
                Section("Source") {
                    TextField("Name", text: $rule.name, prompt: Text("Open source reviews"))
                    Picker(
                        "Account",
                        selection: Binding(get: { rule.scope.accountID }, set: { rule.scope = IntegrationScope($0) })
                    ) {
                        if !hasAccount { Text("Unavailable").tag(rule.scope.accountID) }
                        ForEach(accounts) { account in
                            let name = model.providers.first { $0.id == account.id.providerID }?.definition.name
                            Text("\(name ?? account.id.providerID.rawValue) / \(account.name) (\(account.id.stableID))")
                                .tag(account.id)
                        }
                    }
                }
                if let fields = provider?.definition.activityFields { filters(fields) }
                destination
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Button("Send Test Event…") { confirming = true }.disabled(!hasTarget || provider?.sample == nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { perform(test: false) }.keyboardShortcut(.defaultAction)
                    .disabled(
                        !hasTarget || !hasAccount || matcher.problem != nil
                            || rule.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding()
        }
        .frame(width: 580, height: 610)
        .background(Color(nsColor: .windowBackgroundColor))
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .onChange(of: address) { feedback = nil }
        .onChange(of: bearer) { feedback = nil }
        .onChange(of: replace) { feedback = nil }
        .task(id: Preview(scope: rule.scope, filters: rule.filters)) {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let count = await model.preview(matcher)
            if !Task.isCancelled { self.count = count }
        }
        .confirmationDialog(
            "Send a synthetic event to this webhook?", isPresented: $confirming, titleVisibility: .visible
        ) {
            Button("Send Test Event") { perform(test: true) }
        } message: {
            Text("This sends a real request and may start a workflow. It contains only example data.")
        }
    }

    private func filters(_ fields: [ActivityField]) -> some View {
        Section("Match all conditions") {
            ForEach(rule.filters.indices, id: \.self) { index in
                let filter = rule.filters[index]
                FilterRow(filter: filter, field: fields.first { $0.id == filter.field }) { updated in
                    guard rule.filters.indices.contains(index) else { return }
                    if let updated { rule.filters[index] = updated } else { rule.filters.remove(at: index) }
                }
            }
            Menu("Add Filter") {
                ForEach(fields) { field in
                    Button(field.name) {
                        rule.filters.append(
                            IntegrationFilter(field: field.id, operation: field.operators[0].rawValue, values: []))
                    }
                }
            }.fixedSize()
            if let problem = matcher.problem {
                Text(problem).foregroundStyle(.orange)
            } else {
                Text("\(count) matches in the local inbox. Only future activity will be sent.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var destination: some View {
        Section("Webhook") {
            if existing { Toggle("Replace saved URL and credentials", isOn: $replace) }
            if !existing || replace {
                SecureField("URL", text: $address, prompt: Text("https://…"))
                SecureField("Bearer token", text: $bearer, prompt: Text("Optional"))
                if !hasTarget && !address.isEmpty {
                    Text("Use HTTPS or a loopback URL and a valid token.").foregroundStyle(.orange)
                }
            }
            Text("The receiver gets the account name, title, link and provider metadata. Use a trusted destination.")
                .font(.caption).foregroundStyle(.secondary)
            if let feedback { Text(feedback) }
        }
    }

    private func perform(test: Bool) {
        feedback = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                if test, let provider {
                    let status = try await model.test(provider: provider, draft: rule, endpoint: endpoint)
                    feedback =
                        (200...299).contains(status)
                        ? "Test accepted (HTTP \(status))." : "Test failed (HTTP \(status))."
                } else if !test {
                    try await model.save(rule, endpoint: endpoint)
                    dismiss()
                }
            } catch {
                feedback =
                    test ? "Test failed. Check the URL and credentials." : "Could not update configuration or Keychain."
            }
        }
    }
}

private struct FilterRow: View {
    let filter: IntegrationFilter
    let field: ActivityField?
    let change: (IntegrationFilter?) -> Void

    var body: some View {
        HStack {
            Text(field?.name ?? filter.field)
            Spacer()
            if let field, field.operators.contains(where: { $0.rawValue == filter.operation }) {
                if field.choices.isEmpty {
                    Picker("Operator", selection: binding(\.operation)) {
                        ForEach(field.operators, id: \.self) { operation in
                            Text(operation.rawValue.replacingOccurrences(of: "_", with: " ")).tag(operation.rawValue)
                        }
                    }.labelsHidden().frame(width: 120)
                    textValues
                } else {
                    Menu(filter.values.isEmpty ? "Choose values" : filter.values.joined(separator: ", ")) {
                        ForEach(field.choices, id: \.self) { value in
                            Toggle(
                                value,
                                isOn: Binding(
                                    get: { filter.values.contains(value) },
                                    set: { enabled in
                                        var updated = filter
                                        updated.values.removeAll { $0 == value }
                                        if enabled { updated.values.append(value) }
                                        change(updated)
                                    }))
                        }
                    }.frame(maxWidth: 300)
                }
            } else {
                Text("Unsupported").foregroundStyle(.orange)
            }
            Button("Remove filter", systemImage: "minus.circle") { change(nil) }.labelStyle(.iconOnly)
        }
    }

    private var textValues: some View {
        let values = filter.values.isEmpty ? [""] : filter.values
        return VStack {
            ForEach(values.indices, id: \.self) { index in
                HStack {
                    TextField(
                        index == 0 ? "Value" : "Or",
                        text: Binding(
                            get: { values[index] },
                            set: { text in
                                var updated = filter
                                updated.values = values
                                updated.values[index] = text
                                change(updated)
                            }), prompt: Text(index == 0 ? "Value" : "Or")
                    ).labelsHidden()
                    if values.count > 1 {
                        Button("Remove value", systemImage: "minus") {
                            var updated = filter
                            updated.values.remove(at: index)
                            change(updated)
                        }.labelStyle(.iconOnly)
                    }
                }
            }
            Button("Add alternative", systemImage: "plus") {
                var updated = filter
                updated.values.append("")
                change(updated)
            }.controlSize(.small).disabled(values.contains(""))
        }.frame(width: 195)
    }

    private func binding<Value>(_ path: WritableKeyPath<IntegrationFilter, Value>) -> Binding<Value> {
        Binding(
            get: { filter[keyPath: path] },
            set: { value in
                var updated = filter
                updated[keyPath: path] = value
                change(updated)
            })
    }
}
