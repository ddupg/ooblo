# Releasing Ooblo

## Rehearse in GitHub Actions

Run **Release → Run workflow** on `main`. A manual run only uploads the
`ooblo-macos` Actions artifact, even if the selected ref is a tag. It contains
the universal ZIP, its SHA-256 file, `build-info.txt`, and a preview of
`ooblo.rb` pointing at the planned release URL. Check the version, build number,
source commit and signature in the build record.

The default `adhoc` mode requires no Apple credentials. The app has an ad hoc
signature and Apple has not notarized it. [Gatekeeper](https://support.apple.com/en-us/102445)
may block the downloaded app on first launch, including installations via
Homebrew. The release notes include this warning.

## Publish

1. Prepare the version and build number in the Xcode project on `main`.
   Rehearse and verify the candidate before tagging.
2. Confirm that `ddupg/homebrew-ddupg` has `update-ooblo.yml` on its default
   branch and set the Ooblo Actions secret `HOMEBREW_DDUPG_DISPATCH_TOKEN`.
   A fine-grained token needs Contents write and Actions read on the tap.
3. Push a new `vMAJOR.MINOR.PATCH` tag on the reviewed commit. The workflow
   checks ancestry against `main`, runs the full checks, and requires the tag
   to match the built app's version. It verifies the ZIP and checks the remote
   tag against the packaged commit before creating the GitHub Release with
   generated notes, `Ooblo-<version>-macos.zip` and its `.zip.sha256`.
4. Check the **update-homebrew-tap** job. It sends `ooblo_release_published`
   with `tag_name`, `version`, `source_repo` and `dispatch_id` in `client_payload`.
   The tap run title must end in `(<dispatch_id>)`. The job waits up to 20
   minutes for that run to succeed.

If the tap fails, the GitHub Release is already public. Inspect the downstream
run and the Cask before retrying. Fix the tap or its token and re-run only the
failed job. Keep the published tag and assets unchanged.

## Enable Apple notarization

Configure the following Actions secrets on a trusted macOS runner setup.

| Secret | Value |
| --- | --- |
| `OOBLO_DEVELOPER_ID` | Full Developer ID Application signing identity |
| `OOBLO_CERTIFICATE_BASE64` | Base64-encoded PKCS#12 export including the private key |
| `OOBLO_CERTIFICATE_PASSWORD` | Password for that export |
| `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_PASSWORD` | Apple account, team ID and app-specific password for notarytool |

Set the Actions **variable** `OOBLO_SIGNING_MODE` to `notarized` and rehearse
on `main`. This also submits the rehearsal to Apple. The signing step uses a
temporary keychain and deletes it on exit. Missing credentials or failed
notarization stop the build. The script staples the ticket, repacks the app,
and verifies the final ZIP and its extracted app before staging the files.

## Build locally

Use a clean checkout with Xcode 27.3 and run the checks before packaging.

```sh
./scripts/check.sh
./scripts/package.sh
```

The script builds a universal Release app and creates a ZIP, a SHA-256 file, a
build record, and local Cask under a new directory in `.build/Release`. The local
Cask uses the candidate on this machine. The script checks the checksum,
architectures and signature of a fresh extraction in `verified`.

Set `OOBLO_ALLOW_ADHOC_DISTRIBUTION=1` to also generate the CI Cask preview
in `distribution/ooblo.rb` for an ad hoc build. Notarized builds generate the
preview automatically. Neither command publishes anything.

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
- Verify the uploaded asset against the published Cask's checksum. Repeat both
  installs on a clean Mac account. For notarized builds, also check the stapled
  ticket and Gatekeeper assessment.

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
