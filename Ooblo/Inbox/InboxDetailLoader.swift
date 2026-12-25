import OobloCore
import SwiftUI

struct VisibleInboxDetails: Hashable, Sendable {
    let group: NotificationGroup.ID
    let registration: NotificationStore.Registration
    let requests: Set<InboxDetailRequest>
}

@Observable @MainActor
final class InboxDetailLoader {
    typealias Resolve = (Set<InboxDetailRequest>, NotificationStore.Registration) async throws
        -> [InboxDetailRequest: String]

    private(set) var hasPending = false
    private var resolved: [VisibleInboxDetails: [InboxDetailRequest: String]] = [:]
    @ObservationIgnored private var visible: Set<VisibleInboxDetails> = []

    func text(for row: VisibleInboxDetails) -> [InboxDetailRequest: String] { resolved[row] ?? [:] }

    func visibilityChanged(from old: VisibleInboxDetails?, to new: VisibleInboxDetails?) {
        if let old {
            visible.remove(old)
            if resolved[old] != nil { resolved.removeValue(forKey: old) }
        }
        if let new { visible.insert(new) }
        updatePending()
    }

    func retryUnavailable() {
        resolved = resolved.filter { !$0.value.isEmpty }
        updatePending()
    }

    func load(using resolve: Resolve) async {
        // Collect the rows laid out in the same pass before starting a request.
        try? await Task.sleep(for: .milliseconds(60))
        while !Task.isCancelled, let first = visible.first(where: { resolved[$0] == nil }) {
            let rows = visible.filter { $0.registration == first.registration && resolved[$0] == nil }
            let requests = rows.reduce(into: Set<InboxDetailRequest>()) { $0.formUnion($1.requests) }
            let result = (try? await resolve(requests, first.registration)) ?? [:]
            guard !Task.isCancelled else { return }
            for row in rows where visible.contains(row) {
                resolved[row] = result.filter { row.requests.contains($0.key) }
            }
            updatePending()
        }
    }

    private func updatePending() {
        let pending = visible.contains { resolved[$0] == nil }
        if hasPending != pending { hasPending = pending }
    }
}

struct InboxDetailVisibility: ViewModifier {
    let row: VisibleInboxDetails
    let loader: InboxDetailLoader
    @State private var visibleRow: VisibleInboxDetails?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: VisibleInboxDetails?.self) { geometry in
                // Lazy stacks can lay out rows outside the viewport.
                guard let bounds = geometry.bounds(of: .scrollView),
                    bounds.intersects(geometry.frame(in: .scrollView))
                else { return nil }
                return row
            } action: { current in
                loader.visibilityChanged(from: visibleRow, to: current)
                visibleRow = current
            }
            .onDisappear {
                loader.visibilityChanged(from: visibleRow, to: nil)
                visibleRow = nil
            }
    }
}
