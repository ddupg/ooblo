# Add a notification provider

Keep API details in a Swift package target that depends on OobloCore. Use
[GitHubSession](../Packages/OobloKit/Sources/OobloGitHub/GitHubSession.swift)
as an example of a network-backed session. Register the new provider at the
app boundary. The app ships its providers at build time.

## Start with a read-only feed

This fixture models a service that emits mentions and has no read state.
Use a stable event timestamp supplied by the service. Generating a timestamp
at fetch time would turn every poll into a new notification.

```swift
import Foundation
import OobloCore

struct FeedSession: ProviderSession {
    let provider = ProviderDefinition(
        id: ProviderID("feed"), name: "Feed", filterReasons: [.mention])
    let account: NotificationAccount
    let eventTime: Date

    init(eventTime: Date) {
        self.eventTime = eventTime
        account = NotificationAccount(
            id: AccountID(providerID: provider.id, stableID: "42"), name: "Sam")
    }

    func sync(validator: String?) async throws -> NotificationSyncResult {
        let event = InboxNotification(
            id: NotificationID(accountID: account.id, remoteID: "7"),
            title: "You were mentioned", updatedAt: eventTime,
            reason: .mention, isUnread: false)
        let snapshot = try NotificationSnapshot(accountID: account.id, notifications: [event])
        return NotificationSyncResult(update: .snapshot(snapshot), pollInterval: .seconds(60))
    }

    func perform(_ operation: NotificationOperation, on ids: Set<NotificationID>) async
        -> NotificationActionResults
    {
        ids.reduce(into: NotificationActionResults()) { results, id in
            let error = id.accountID == account.id
                ? ProviderSessionError.unsupportedOperation : .wrongAccount
            results[id] = .failure(error)
        }
    }
}
```

Register a session with the coordinator in a test. The first snapshot is
silent. A later event can trigger an alert even if it contributes nothing
to the menu bar count. Declare supported reason filters on the definition.
For sources with read status, opt in with `supportsReadStatus` and advertise
`.markRead` only on items that allow it. Grouping definitions and stable
group IDs belong to the source. Core computes groups after filtering.

Use `ProviderDefinition.inboxDetails` to supply short row labels in display order.
For example, a build provider can return `[.text("main"), .text("Failed")]`
independently of the notification reason used by filters and integrations.
For a label that requires I/O, return `.deferred(key)` and implement
`resolveInboxDetails(_:)` in the session. The key is opaque to the inbox.
Use a stable key for text that can be reused within one account, and reject
foreign notification IDs before making a request. The inbox requests batches
of visible details on demand. Results live in a bounded in-memory cache for
the current account connection.

## Connect an account

For a token-based service, add a `TokenProvider` beside the GitHub adapter and
include it in the array passed to `AccountSettings` in AppContainer. Give it a
distinct Keychain service, a token field label, optional help link, authentication,
restoration and actionable error messages. Verify the returned account identity
before saving or using credentials. Include the instance or workspace in
`stableID` when IDs are unique only within that instance.

## Test the boundaries

- Register two providers with the same login, account ID and event ID. Replace
  credentials and disconnect one. Verify the other account, its settings and
  its token survive. Fail one provider's restore and check the next still runs.
- Fail the last page of a poll. Keep the last complete snapshot. Return
  `.unchanged` only for a matching account and query validator. Change the
  read scope in flight and verify a late page cannot replace the new scope.
- Simulate authentication failure and rate limiting during polling, writes
  and deferred link resolution. Respect the account's deadline on every page.
  Direct web links and other accounts should remain usable.
- Replay an event, then advance its timestamp. Expect one alert for the update.
  Disconnect while a request or alert is pending. A late completion must not
  populate a later registration or issue a new alert.
- Verify unsupported filters, read indicators and write actions stay hidden.
  When writes are supported, preserve newer versions and return one result
  per requested ID, including rejected foreign IDs.

Run [the project checks](../CONTRIBUTING.md) with synthetic credentials and a
stub transport. Keep tokens, private links and real notification content out
of fixtures and screenshots.
