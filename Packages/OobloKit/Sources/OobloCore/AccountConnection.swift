import Foundation

extension NotificationCoordinator {
    struct Connection {
        let session: any ProviderSession
        let registration: NotificationStore.Registration
        var validator: String?
        var includingRead = true
        var interval = Duration.seconds(60)
        var nextPoll: Duration
        var state: AccountSyncState = .waiting
        var failures = 0
        var resumeRequestsAfter: Duration?
        var watermark: ActivityWatermark?
        var pendingScopedReads: [MarkReadScope: Date] = [:]
        var inboxDetails = InboxDetailCache()

        mutating func confirmScopedReads(in store: NotificationStore) {
            pendingScopedReads = pendingScopedReads.filter { scope, cutoff in
                !store.unreadNotifications(in: scope, through: cutoff).isEmpty
            }
        }

        mutating func scheduleNextPoll(_ update: NotificationSyncResult, clock: PollingClock) {
            if let suggested = update.pollInterval, suggested > .zero { interval = suggested }
            nextPoll = clock.now() + interval
        }

        func requestError(at now: Duration) -> ProviderSessionError? {
            if state == .authenticationRequired { return .authenticationRequired }
            if let resumeRequestsAfter, now < resumeRequestsAfter { return .rateLimited(retryAt: nil) }
            return nil
        }

        /// Poll intervals apply only to sync. Authentication and rate limits apply to every remote operation.
        @discardableResult
        mutating func recordFailure(_ error: any Error, clock: PollingClock) -> Bool {
            switch error {
            case ProviderSessionError.authenticationRequired:
                state = .authenticationRequired
            case ProviderSessionError.rateLimited(let retryAt):
                let seconds = max(retryAt?.timeIntervalSince(clock.wallTime()) ?? 60, 0)
                let resume = clock.now() + .seconds(seconds)
                resumeRequestsAfter = max(resumeRequestsAfter ?? resume, resume)
                nextPoll = max(nextPoll, resume)
                if state != .authenticationRequired { state = .retrying }
            default:
                return false
            }
            return true
        }
    }
}
