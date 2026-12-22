import Testing

@testable import OobloCore

@Test(arguments: [true, false])
func activityDoesNotRequireUnreadForStatelessSources(supportsReadStatus: Bool) throws {
    let provider = ProviderDefinition(id: ProviderID("feed"), name: "Feed", supportsReadStatus: supportsReadStatus)
    let account = StubProvider.account("shared", provider: provider)
    let first = StubProvider.item("1", account: account, time: 1, unread: false)
    let second = StubProvider.item("2", account: account, time: 2, unread: false)
    let initial = try StubProvider.snapshot(account, [first], provider: provider)
    let next = try StubProvider.snapshot(account, [first, second], provider: provider)
    var watermark = ActivityWatermark()
    #expect(watermark.advance(with: initial, previous: nil, supportsReadStatus: supportsReadStatus).isEmpty)
    let events = watermark.advance(with: next, previous: initial, supportsReadStatus: supportsReadStatus)
    #expect(events.map(\.id) == (supportsReadStatus ? [] : [second.id]))
    #expect(watermark.advance(with: next, previous: next, supportsReadStatus: supportsReadStatus).isEmpty)
}
