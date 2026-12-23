import Foundation
import OobloCore
import Testing

@Test func scopeAndVisibleRowsDetermineInboxControls() throws {
    let feed = ProviderDefinition(id: ProviderID("feed"), name: "Feed")
    let reviews = ProviderDefinition(
        id: ProviderID("reviews"), name: "Reviews",
        supportsReadStatus: true, filterReasons: [.reviewRequested],
        inboxDetails: { _ in [.text("main"), .text("Approval needed"), .deferred("job-status")] })
    var store = NotificationStore()
    for provider in [feed, reviews] {
        let id = AccountID(providerID: provider.id, stableID: "42")
        let registration = store.register(NotificationAccount(id: id, name: "Sam"), provider: provider)
        let item = InboxNotification(
            id: NotificationID(accountID: id, remoteID: "1"),
            title: "Update", updatedAt: Date(), reason: .reviewRequested, isUnread: provider.supportsReadStatus,
            actions: provider.supportsReadStatus ? [.markRead] : [])
        let snapshot = try NotificationSnapshot(accountID: id, notifications: [item])
        store.apply(NotificationSyncResult(update: .snapshot(snapshot)), to: registration)
        let installedProvider = try #require(store.provider(id.providerID))
        #expect(
            installedProvider.inboxDetails(item)
                == (provider.id == reviews.id
                    ? [.text("main"), .text("Approval needed"), .deferred("job-status")] : []))
    }
    #expect(store.filterReasons(in: .all) == [.reviewRequested])
    #expect(store.supportsReadStatus(in: .all))
    #expect(store.inbox().canMarkRead)
    #expect(!store.inbox(reason: .mention).canMarkRead)
    let scope = InboxScope.provider(feed.id)
    #expect(store.filterReasons(in: scope).isEmpty)
    #expect(!store.supportsReadStatus(in: scope))
    #expect(!store.inbox(in: scope).canMarkRead)
}
