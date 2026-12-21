# Ooblo 0.1 release candidate

Ooblo 0.1 provides a native menu bar inbox for multiple GitHub accounts on
macOS 14 and later, on Apple Silicon and Intel.

- Browse by account or repository, switch to a timeline, and filter mentions
  and review requests.
- Mark notifications as read individually, by group, or across selected accounts.
- Connect accounts using a classic GitHub personal access token with the
  `notifications` scope. Credentials stay in Keychain.

## Build a candidate

Use a clean checkout with Xcode 26.3 and run the checks before packaging.

```sh
./scripts/check.sh
./scripts/package.sh
```

The script builds a universal Release app and creates a ZIP, a SHA-256 file, a
build record, and two Casks under a new directory in `.build/Release`. The Cask
under `local` uses the local candidate. The Cask under `distribution` points to
the corresponding versioned GitHub release asset.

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
  Check the installed app, uninstall the Cask, and remove the temporary tap.
  [Homebrew Cask Cookbook](https://docs.brew.sh/Cask-Cookbook)
- For public distribution, verify the stapled ticket and Gatekeeper assessment,
  then verify that the uploaded asset matches the Cask's checksum. Repeat the
  direct and Homebrew install on a clean Mac account with the distribution asset.
