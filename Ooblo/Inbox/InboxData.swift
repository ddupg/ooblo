import Foundation
import OobloCore

struct InboxData: Sendable {
    let store: NotificationStore
    var sync: SyncOverview?

    func syncStatus(in scope: InboxScope, locale: Locale) -> String {
        guard let sync else { return "" }
        if !sync.isOnline { return "Offline" }
        let states = sync.accounts.filter { id, _ in
            switch scope {
            case .all: true
            case .provider(let provider): id.providerID == provider
            case .account(let account): id == account
            }
        }.values
        if states.contains(.syncing) { return "Syncing…" }
        if states.contains(.authenticationRequired) { return "Reconnect an account in Settings" }
        if states.contains(.retrying) { return "Sync will retry" }
        if let newest = states.compactMap({ state -> Date? in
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
