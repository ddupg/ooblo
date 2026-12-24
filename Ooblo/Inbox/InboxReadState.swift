import OobloCore
import SwiftUI

@Observable @MainActor
final class InboxReadState {
    typealias Submit = @Sendable (Set<ReadTarget>) async -> NotificationActionResults
    typealias SubmitScope = @Sendable (ScopedReadTarget, Date) async throws -> ScopedReadOutcome

    enum Confirmation {
        case notifications(Set<ReadTarget>)
        case scope(ScopedReadTarget, message: String)

        var message: String {
            switch self {
            case .notifications(let ids): "\(ids.count) notifications in this group and filter"
            case .scope(_, let message): message
            }
        }
    }

    // Launch Services can report acceptance off the main actor.
    static func openCompletion(for target: ReadTarget, using submit: @escaping Submit) -> @Sendable (Bool) -> Void {
        { accepted in
            guard accepted else { return }
            Task { _ = await submit([target]) }
        }
    }

    var isSelecting = false
    var selected: Set<ReadTarget> = []
    var confirmation: Confirmation?
    private var submission: Task<Void, Never>?
    var isSubmitting: Bool { submission != nil }
    private(set) var progress = ""
    private(set) var isSubmittingScope = false

    func stop() {
        submission?.cancel()
    }

    private(set) var failed: Set<ReadTarget> = []
    private(set) var feedback = ""

    func clearFeedback() {
        feedback = ""
    }

    func toggle(_ id: ReadTarget) {
        if !selected.insert(id).inserted { selected.remove(id) }
    }

    func cancelSelection() {
        isSelecting = false
        selected.removeAll()
    }

    func submit(_ ids: Set<ReadTarget>, names: [AccountID: String], using submit: @escaping Submit) {
        guard !ids.isEmpty, !isSubmitting else { return }
        confirmation = nil
        cancelSelection()
        progress = "Marking as read…"
        submission = Task { [weak self] in
            var batch = ReadBatch(ids)
            var results: NotificationActionResults = [:]
            while batch.remaining > 0 && !Task.isCancelled {
                let round = batch.nextRound()
                let outcomes = await submit(round)
                results.merge(outcomes) { _, latest in latest }
                self?.progress = "Processed \(ids.count - batch.remaining) of \(ids.count)"
            }
            self?.finish(ids, results: results, names: names)
        }
    }

    func submit(
        _ target: ScopedReadTarget, through cutoff: Date, names: [AccountID: String],
        using submit: @escaping SubmitScope
    ) {
        guard !isSubmitting else { return }
        confirmation = nil
        cancelSelection()
        progress = "Marking as read…"
        isSubmittingScope = true
        submission = Task { [weak self] in
            do {
                let outcome = try await submit(target, cutoff)
                self?.finishScope(outcome, names: names)
            } catch {
                self?.feedback = "Couldn’t mark notifications as read"
            }
            self?.isSubmittingScope = false
            self?.submission = nil
        }
    }

    private func finishScope(_ outcome: ScopedReadOutcome, names: [AccountID: String]) {
        switch outcome {
        case .completed: feedback = "Marked as read"
        case .awaitingSync: feedback = ""
        case .notifications(let results): feedback = summary(results, names: names)
        }
    }

    private func finish(_ targets: Set<ReadTarget>, results: NotificationActionResults, names: [AccountID: String]) {
        submission = nil
        failed.subtract(targets)
        failed.formUnion(
            targets.filter {
                if case .failure? = results[$0.id] { return true }
                return false
            })
        isSelecting = false
        feedback = summary(results, names: names)
        if results.count < targets.count {
            feedback = "Stopped after \(results.count) of \(targets.count) · \(feedback)"
        }
    }

    private func summary(_ results: NotificationActionResults, names: [AccountID: String]) -> String {
        Dictionary(grouping: results, by: \.key.accountID).map { id, outcomes in
            let name = names[id] ?? id.stableID
            let success = outcomes.count { if case .success = $0.value { true } else { false } }
            let failures = outcomes.count - success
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
    let selected: Set<ReadTarget>
    let retry: Set<ReadTarget>
    let names: [AccountID: String]
    let canSelect: Bool
    let canSubmit: Bool
    let onSubmit: (Set<ReadTarget>) -> Void

    var body: some View {
        HStack {
            if state.isSubmitting {
                Text(state.progress).font(.caption).foregroundStyle(.secondary)
                Spacer()
                if !state.isSubmittingScope { Button("Stop", action: state.stop).buttonStyle(.plain) }
            } else if state.isSelecting {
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
                Text(status)
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .lineLimit(2)
                    .help(status)
                Spacer()
                if !retry.isEmpty {
                    retryMenu
                }
                if canSelect {
                    Button("Select", systemImage: "checklist") { state.isSelecting = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .disabled(!canSubmit)
                }
            }
        }
        .padding(.horizontal, 4)
        .frame(minHeight: 24)
    }

    private var selectedDescription: String {
        let accounts = Set(selected.map(\.id.accountID)).compactMap { names[$0] }.sorted()
        return (["\(selected.count) selected"] + accounts).joined(separator: " · ")
    }

    private var retryMenu: some View {
        let byAccount = Dictionary(grouping: retry, by: \.id.accountID)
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
