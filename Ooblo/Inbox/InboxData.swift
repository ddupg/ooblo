import Foundation
import OobloCore

struct InboxData: Sendable {
    let store: NotificationStore
    var sync: SyncOverview?

    func syncStatus(in scope: InboxScope, locale: Locale) -> String {
        guard let sync else { return "" }
        if !sync.isOnline { return "Offline" }
        let states = sync.accounts.filter { scope.contains($0.key) }
        if states.values.contains(.syncing) { return "Syncing…" }
        if !sync.queuedRefreshes.isDisjoint(with: states.keys) { return "Refresh queued for the next allowed poll" }
        if states.values.contains(.authenticationRequired) { return "Reconnect an account in Settings" }
        if states.values.contains(.retrying) { return "Sync will retry" }
        if let newest = states.values.compactMap({ state -> Date? in
            if case .current(let date) = state { return date }
            return nil
        }).max() {
            return
                "Synced \(newest.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(locale)))"
        }
        return states.isEmpty ? "" : "Waiting to sync"
    }
}

extension InboxView {
    enum Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case mentions = "Mentions"
        case reviews = "Reviews"

        var id: Self { self }

        var reason: NotificationReason? {
            switch self {
            case .all: nil
            case .mentions: .mention
            case .reviews: .reviewRequested
            }
        }

        func count(in summary: UnreadSummary) -> Int {
            switch self {
            case .all: summary.total
            case .mentions: summary.mentions
            case .reviews: summary.reviewRequests
            }
        }
    }
}
extension InboxData {
    static func updates(from coordinator: NotificationCoordinator) async -> AsyncStream<Self> {
        let source = await coordinator.changes()
        let (stream, continuation) = AsyncStream<Self>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let task = Task {
            for await _ in source {
                let state = await coordinator.inboxSnapshot()
                continuation.yield(Self(store: state.store, sync: state.sync))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }
}
