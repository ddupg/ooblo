# Contributing to Ooblo

Open an issue to discuss new features or dependencies before starting a large change.
Keep pull requests focused and run `./scripts/check.sh` before submitting.
Include a regression test for behavior changes and screenshots for visual changes.
Use synthetic data in tests and screenshots. Keep credentials and real inbox
content out of issues. [Report vulnerabilities privately](SECURITY.md).

See [architecture](docs/architecture.md), [adding a provider](docs/providers.md)
and [performance checks](Benchmarks/README.md).

## Build from source

Select Xcode 27.3 and clone the repository.

```sh
git clone https://github.com/ddupg/ooblo.git
cd ooblo
open Ooblo.xcodeproj
```

Run the Ooblo scheme in Xcode. To try the menu bar without a GitHub account,
use the [menu bar demo](Design/README.md#menu-bar).

To build a standalone app, run `./scripts/package.sh` from the repository
root. Extract the ZIP in the directory printed by the script. Quit any
running copy of Ooblo before opening the local build. See the
[release guide](docs/release.md) for verification and publishing.

## Swift checks

Run `./scripts/lint.sh` for just the lint checks or `./scripts/check.sh` for the full CI suite.
Both use Xcode's swift-format and download a checksum-verified SwiftLint release into
`.build/tools` on first use. Both checks treat warnings as errors.

To format a file, run `xcrun swift-format format --in-place path/to/File.swift`.
