# Ooblo

See work and personal GitHub notifications in one native macOS menu bar inbox.
Filter mentions or review requests across accounts, then mark a single thread,
a repository group or a selection as read.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/inbox-dark.png">
  <img src="docs/inbox.png" width="414" alt="Ooblo inbox showing 12 unread notifications across Work and Personal, grouped by repository">
</picture>

*SwiftUI preview with synthetic accounts and notifications.*
[Menu bar states](Design/menu-bar-states.png)

## Build and install

Ooblo targets macOS 14 or later on Apple Silicon and Intel. **Build from source**
for now. There is no official notarized download or public Homebrew tap yet.

With Xcode 27.3 selected as your developer directory, run the following in Terminal.

```sh
git clone https://github.com/ddupg/ooblo.git
cd ooblo
./scripts/package.sh
```

Open the candidate directory printed by the script. Extract the ZIP, move
`Ooblo.app` to Applications, then open it and look for the eyes in the menu bar.
This build is signed locally for use on the build machine.
[Package verification](docs/release.md)

## Connect GitHub

1. Open **Settings** from the menu bar inbox and choose **Add GitHub account**.
2. [Create a classic personal access token](https://github.com/settings/tokens/new?scopes=notifications)
   with just the `notifications` scope. Ooblo reads your inbox and marks threads
   as read on GitHub. You can leave the broader `repo` scope unchecked.
3. Paste the token into Settings and connect. Repeat for each GitHub.com account.

Ooblo starts with **Unread only**. Choose **Read and unread** in Settings for
all GitHub accounts or override it for one account. Loading history may wait
until the next permitted sync. The menu bar count always reflects unread items.

**Opening a notification can mark it as read.** When macOS accepts a direct
link or a resolved release link, Ooblo requests the change for the account
that received the notification. Your browser may be signed into a different
account. Ooblo cannot confirm that the page loaded. A fallback link labeled
**Open in inbox** leaves the notification unchanged.

[Preference file and migration](docs/configuration.md)

## Forward activity

Open **Settings → Integrations** to send new notifications and thread
updates to a webhook. Choose an account and filters before saving.
The first sync establishes a baseline. Delivery is best effort while
Ooblo is running, independent of macOS notification permission.

<img src="docs/integrations/list.png" alt="Integration settings with an example GitHub rule" width="620">

[Webhook format and retries](docs/integrations/webhooks.md) · [Set up Orca](docs/integrations/orca.md)

## Development

Open `Ooblo.xcodeproj` or run `./scripts/check.sh` to lint, test and build.
A Debug build can [simulate menu bar events](Design/README.md#menu-bar).
Use the [offline benchmarks](Benchmarks/README.md) to measure memory, CPU
and wakeups with synthetic accounts.

[Contributing](CONTRIBUTING.md) · [MIT License](LICENSE)
