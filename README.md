# Ooblo

Ooblo is a native macOS menu bar inbox for GitHub notifications across multiple
accounts. Browse by repository or in a timeline, filter mentions and review
requests, and mark individual notifications or a selection as read.

## Installation

Ooblo requires macOS 14 or later and supports Apple Silicon and Intel. For a
local build, run `./scripts/package.sh` to make a ZIP. Extract it, move
`Ooblo.app` to Applications, and open it from there. Ooblo appears in the menu
bar. [Candidate verification and Homebrew](docs/release.md)

## Connect GitHub

Open the Ooblo menu bar item, choose **Settings**, and add a GitHub account.
Use a classic personal access token with the `notifications` scope. Add each
account separately. Ooblo keeps credentials in macOS Keychain, and you can
replace or remove them from Settings.
[Create a GitHub token](https://github.com/settings/tokens/new?scopes=notifications)

## Development

Use Xcode 26.3 with Swift 6. Open `Ooblo.xcodeproj` or run `./scripts/check.sh`
to lint, test, and build. A Debug build can also simulate menu bar events.
[Menu bar demo](Design/README.md#menu-bar)

[Contributing](CONTRIBUTING.md) · [MIT License](LICENSE)
