import Foundation
import Testing

@testable import OobloCore

@Test func activitySkipsHistoryAndRepeatedVersions() throws {
    let account = StubProvider.account("shared")
    var watermark = ActivityWatermark()
    var previous: NotificationSnapshot?
    func item(_ id: String, _ time: Double, _ unread: Bool) -> InboxNotification {
        StubProvider.item(id, account: account, time: time, unread: unread)
    }
    func advance(_ rows: [InboxNotification], history: Bool = true) throws -> [String] {
        let next = try StubProvider.snapshot(account, rows)
        defer { previous = next }
        return watermark.advance(with: next, previous: previous, includingRead: history).map(\.id.remoteID)
    }
    #expect(try advance([item("a", 5, true)], history: false).isEmpty)
    #expect(try advance([item("a", 5, false), item("b", 10, false)]).isEmpty)
    #expect(
        try advance([item("a", 6, false), item("b", 10, false), item("c", 10, true), item("old", 2, true)]) == [
            "c", "a",
        ])
    #expect(try advance([item("a", 5, true)]).isEmpty)
    #expect(try advance([item("a", 6, true), item("c", 10, true)]).isEmpty)
    #expect(try advance([item("a", 7, false), item("c", 11, false)]) == ["c", "a"])
}

final class ActivityRecorder: ActivitySink, @unchecked Sendable {
    private let lock = NSLock()
    private var received: [NotificationActivity] = []
    private var removed: [AccountID] = []
    var events: [NotificationActivity] { lock.withLock { received } }
    var cancellations: [AccountID] { lock.withLock { removed } }
    func receive(_ activity: NotificationActivity) { lock.withLock { received.append(activity) } }
    func cancel(for account: AccountID) { lock.withLock { removed.append(account) } }
}

@Test(arguments: [true, false])
func alertEligibilityIsIndependentOfActivity(supportsReadStatus: Bool) throws {
    let provider = ProviderDefinition(id: ProviderID("feed"), name: "Feed", supportsReadStatus: supportsReadStatus)
    let account = StubProvider.account("shared", provider: provider)
    let item = StubProvider.item("1", account: account, time: 1, unread: false)
    var store = NotificationStore()
    let connection = NotificationCoordinator.Connection(
        session: try StubProvider.session(account, [item], provider: provider),
        registration: store.register(account, provider: provider), nextPoll: .zero)
    let sink = ActivityRecorder()
    let alerts = connection.alerts(afterForwarding: [item], to: sink)
    #expect(alerts.isEmpty == supportsReadStatus)
    #expect(sink.events.map(\.notification.id) == [item.id])
}
