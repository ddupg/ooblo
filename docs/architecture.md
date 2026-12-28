# Architecture

Ooblo runs as a single native macOS process. The Xcode app links two library
products from one local Swift package. There are no external package dependencies.

| Target | Owns | Depends on |
| --- | --- | --- |
| Ooblo | App composition, menu bar, inbox, settings and platform services | OobloCore, OobloGitHub, AppKit, SwiftUI |
| OobloCore | Account identity, provider contracts, grouping, scheduling and notification state | Swift standard library, Foundation |
| OobloGitHub | Authentication, API requests, pagination, notification mapping and repository grouping | OobloCore, Foundation |

See [Add a notification provider](providers.md) for a synthetic feed and test checklist.

## Boundaries

- Register providers at the app composition root. Keep provider-specific types out of shared views and the core.
- Scope notification identity and sync state to the provider and account. A read action in one account must never change another account.
- Providers define grouping dimensions and stable group IDs. The core groups a filtered snapshot locally. Missing group data must never hide a notification.
- Use Swift concurrency for synchronization, URLSession and Codable for HTTP, and Keychain for credentials. Views and menu bar updates run on the main actor.

## Notification icons

Providers can supply a system symbol or a template image from their own resource
bundle, with a label for tooltips and VoiceOver. The inbox renders icons at 16 pt
and uses a bell when the provider omits the icon. The unread dot and the reason
are independent of the subject type.

OobloGitHub bundles six unmodified 16 px SVGs from
[Primer Octicons 19.44.0](https://github.com/primer/octicons/tree/29e4a4b83fd280f6bb05ac903e5ea36aa80001b7/icons)
with their [MIT license](../Packages/OobloKit/Sources/OobloGitHub/Resources/Octicons-LICENSE.txt).
GitHub notifications identify the subject type but do not reliably report its
state. Icons use a neutral tint without fetching extra details.

## Inbox dismissal

The status button owns the toggle. The same click can reach an event monitor
before the button action, so neither local nor global monitors may dismiss the
inbox on that left click.

Treat the inbox, its sheets and their child windows as one interaction.
Follow AppKit window ownership before dismissing on a local click. Pass clicks
on another main window through after dismissal. Let a sheet handle Escape
before the inbox. Keep these rules in `PopoverDismissal`, scoped to the visible
popover, so individual views need no dismissal exceptions.

## Lifetime

Keep the status item and a compact notification store alive. Use one scheduler
with separate deadlines and backoff per account. Build grouped views on demand
and release the panel and its subscriptions when it closes. Idle icons use static
frames. Measure the cost of new dependencies and retained state.
