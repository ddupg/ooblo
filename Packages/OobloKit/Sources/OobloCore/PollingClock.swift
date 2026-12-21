import Foundation

/// A monotonic timeline for deadlines. Wall time is only used to interpret server dates.
struct PollingClock: Sendable {
    let now: @Sendable () -> Duration
    let wallTime: @Sendable () -> Date
    let sleepUntil: @Sendable (Duration) async throws -> Void

    static var continuous: Self {
        let clock = ContinuousClock()
        let start = clock.now
        return Self(
            now: { start.duration(to: clock.now) },
            wallTime: { Date() },
            sleepUntil: { try await clock.sleep(until: start + $0, tolerance: .seconds(1)) })
    }
}
