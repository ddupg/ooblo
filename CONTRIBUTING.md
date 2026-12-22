# Contributing to Ooblo

Open an issue to discuss new features or dependencies before starting a large change.
Keep pull requests focused and run `./scripts/check.sh` before submitting.
Include a regression test for behavior changes and screenshots for visual changes.
Use synthetic data in tests and screenshots. Keep credentials and real inbox
content out of issues. [Report vulnerabilities privately](SECURITY.md).

See the [module boundaries](docs/architecture.md) and [performance checks](Benchmarks/README.md).

## Swift checks

Run `./scripts/lint.sh` for just the lint checks or `./scripts/check.sh` for the full CI suite.
Both use Xcode's swift-format and download a checksum-verified SwiftLint release into
`.build/tools` on first use. Both checks treat warnings as errors.

To format a file, run `xcrun swift-format format --in-place path/to/File.swift`.
