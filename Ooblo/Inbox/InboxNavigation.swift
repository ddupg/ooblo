import Foundation
import Observation
import OobloCore

/// Requests can arrive before the panel has received a snapshot or while it is already visible.
@Observable @MainActor
final class InboxNavigation {
    struct Request: Equatable {
        let id = UUID()
        let account: AccountID?
        let unavailable: Bool
    }

    var request: Request?

    func show(_ account: AccountID?, unavailable: Bool) {
        request = Request(account: account, unavailable: unavailable)
    }
}
