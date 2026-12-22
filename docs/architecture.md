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

## Lifetime

Keep the status item and a compact notification store alive. Use one scheduler
with separate deadlines and backoff per account. Build grouped views on demand
and release the panel and its subscriptions when it closes. Idle icons use static
frames. Measure the cost of new dependencies and retained state.
