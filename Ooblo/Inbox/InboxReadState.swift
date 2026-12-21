import OobloCore
import SwiftUI

@Observable @MainActor
final class InboxReadState {
    typealias Submit = (Set<NotificationID>) async -> NotificationActionResults

    var isSelecting = false
    var selected: Set<NotificationID> = []
    var confirmation: Set<NotificationID> = []
    private(set) var isSubmitting = false
    private(set) var failed: Set<NotificationID> = []
    private(set) var feedback = ""

    func toggle(_ id: NotificationID) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }

    func cancelSelection() {
        isSelecting = false
        selected.removeAll()
    }

    func submit(_ ids: Set<NotificationID>, names: [AccountID: String], using submit: @escaping Submit) {
        guard !ids.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        confirmation.removeAll()
        selected.subtract(ids)
        Task { [weak self] in
            let results = await submit(ids)
            self?.finish(ids, results: results, names: names)
        }
    }

    private func finish(
        _ ids: Set<NotificationID>, results: NotificationActionResults, names: [AccountID: String]
    ) {
        isSubmitting = false
        failed.subtract(ids)
        var accepted: [AccountID: Int] = [:]
        var rejected: [AccountID: Int] = [:]
        for id in ids {
            if case .success? = results[id] {
                accepted[id.accountID, default: 0] += 1
            } else {
                rejected[id.accountID, default: 0] += 1
                failed.insert(id)
            }
        }
        isSelecting = false
        feedback = Set(ids.map(\.accountID)).map { id in
            let name = names[id] ?? id.stableID
            let success = accepted[id, default: 0]
            let failures = rejected[id, default: 0]
            switch (success, failures) {
            case (_, 0): return "\(name) · \(success) read"
            case (0, _): return "\(name) · \(failures) failed"
            default: return "\(name) · \(success) read, \(failures) failed"
            }
        }.sorted().joined(separator: "  •  ")
    }
}

struct InboxReadFooter: View {
    let state: InboxReadState
    let syncStatus: String
    let selected: Set<NotificationID>
    let retry: Set<NotificationID>
    let names: [AccountID: String]
    let canSubmit: Bool
    let onSubmit: (Set<NotificationID>) -> Void

    var body: some View {
        HStack {
            if state.isSelecting {
                Text(selectedDescription).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("Cancel") { state.cancelSelection() }
                    .buttonStyle(.plain)
                    .disabled(state.isSubmitting)
                Button {
                    onSubmit(selected)
                } label: {
                    Label("Mark as read", systemImage: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(
                            Color.accentColor.opacity(selected.isEmpty || !canSubmit ? 0.45 : 1),
                            in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(selected.isEmpty || !canSubmit)
            } else {
                let status = state.feedback.isEmpty ? syncStatus : state.feedback
                Text(state.isSubmitting ? "Marking as read…" : status)
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .lineLimit(2)
                    .help(status)
                Spacer()
                if !retry.isEmpty {
                    retryMenu
                }
                Button("Select", systemImage: "checklist") { state.isSelecting = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .disabled(!canSubmit)
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 24)
    }

    private var selectedDescription: String {
        let accounts = Set(selected.map(\.accountID)).compactMap { names[$0] }.sorted()
        return (["\(selected.count) selected"] + accounts).joined(separator: " · ")
    }

    private var retryMenu: some View {
        let byAccount = Dictionary(grouping: retry, by: \.accountID)
        let accounts = byAccount.keys.sorted { (names[$0] ?? $0.stableID) < (names[$1] ?? $1.stableID) }
        return Menu("Retry") {
            ForEach(accounts, id: \.self) { id in
                if let items = byAccount[id] {
                    Button("\(names[id] ?? id.stableID) · \(items.count)") { onSubmit(Set(items)) }
                }
            }
        }
        .fixedSize()
        .disabled(!canSubmit)
    }
}

extension InboxNotification {
    var canMarkRead: Bool { isUnread && actions.contains(.markRead) }
}
