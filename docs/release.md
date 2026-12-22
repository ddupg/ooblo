# Ooblo 0.1 release candidate

Ooblo 0.1 provides a native menu bar inbox for multiple GitHub accounts on
macOS 14 and later, on Apple Silicon and Intel.

- Browse by account or repository, switch to a timeline, and filter mentions
  and review requests.
- Mark notifications as read individually, by group, or across selected accounts.
- Connect accounts using a classic GitHub personal access token with the
  `notifications` scope. Credentials stay in Keychain.

## Build a candidate

Use a clean checkout with Xcode 27.3 and run the checks before packaging.

```sh
./scripts/check.sh
./scripts/package.sh
```

The script builds a universal Release app and creates a ZIP, a SHA-256 file, a
build record, and local Cask under a new directory in `.build/Release`. The local
Cask uses the candidate on this machine. The script checks the checksum,
architectures and signature of a fresh extraction in `verified`.

Only a notarized archive that passes ticket validation and Gatekeeper assessment
gets a `distribution` Cask template. The template references the planned GitHub
release asset. Generating it does not publish a release or installable tap.

The default build uses an ad hoc signature for local verification. To build a
distribution candidate, provide a **Developer ID Application** identity and a
notarytool Keychain profile already configured for your Apple Developer account.

```sh
OOBLO_DEVELOPER_ID='Developer ID Application: Your Name (TEAMID)' \
OOBLO_NOTARY_PROFILE='ooblo-notary' \
./scripts/package.sh
```

The distribution path submits the signed ZIP to Apple, staples the accepted
ticket to the app, and computes the checksum from the resulting archive.
[Apple notarization documentation](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)

## Verify installation

- Check the ZIP against its adjacent `.sha256` file with `shasum -a 256 -c` from
  the candidate directory.
- Extract the ZIP into an empty directory, move the app to an Applications
  directory, and open it. Check for the menu bar item and open Settings to
  verify the first connection path. Quit Ooblo before removing the test copy.
- For Homebrew, commit `local/ooblo.rb` to `Casks/ooblo.rb` in a temporary local
  Git repository. Tap that repository with `brew tap <owner>/<tap> <path>`. If
  the installed Homebrew requires explicit trust, use
  `brew trust --cask <owner>/<tap>/ooblo` for the generated Cask.
  Install `<owner>/<tap>/ooblo` with `brew install --cask --appdir <test-app-dir>`.
  Check the installed app, then uninstall it with
  `HOMEBREW_NO_AUTOREMOVE=1 brew uninstall --cask <owner>/<tap>/ooblo` to keep
  the rehearsal scoped to Ooblo. Remove the temporary tap.
  [Homebrew Cask Cookbook](https://docs.brew.sh/Cask-Cookbook)
- For public distribution, verify the stapled ticket and Gatekeeper assessment,
  then verify that the uploaded asset matches the Cask's checksum. Repeat the
  direct and Homebrew install on a clean Mac account with the distribution asset.

## Historical verification record

The 0.1.0 build 1 candidate was built from clean source
`2bce99cd4ef0550d651d69667a91cc75d1376c40` with Xcode 26.3 on macOS 15.7.1
on Apple Silicon. The checks and Release build passed. The archive contains
both `arm64` and `x86_64` slices.

```text
29bbe3d52bda4622540c5ff3baf4e86a5a5791c4c442292326544775b6c5ec09  Ooblo-0.1.0-macos.zip
```

The direct ZIP installation passed checksum and signature integrity
verification. LaunchServices started the app as a menu bar agent, and the
test copy was removed. The local Homebrew Cask installed and uninstalled the
same archive using an isolated Applications directory.

The archive has an ad hoc signature. Gatekeeper rejected the quarantined
Homebrew copy, and public launch verification is pending a Developer ID
Application certificate and Apple notarization.
[Gatekeeper and notarization](https://support.apple.com/en-us/102445)
