# Releasing Ooblo

## Rehearse in GitHub Actions

Run **Release → Run workflow** on `main`. A manual run only uploads the
`ooblo-macos` Actions artifact, even if the selected ref is a tag. It contains
the universal ZIP, its SHA-256 file, `build-info.txt`, and a preview of
`ooblo.rb` pointing at the planned release URL. Check the version, build number,
source commit and signature in the build record.

Ooblo uses an ad hoc signature and requires no Apple credentials.
Apple has not notarized the app. [Gatekeeper](https://support.apple.com/en-us/102445)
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

To preview the Cask with the planned release URL, run
`OOBLO_ALLOW_ADHOC_DISTRIBUTION=1 ./scripts/package.sh`. This writes
`distribution/ooblo.rb` in the candidate directory without publishing anything.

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
  installs on a clean Mac account.

## Homebrew and first launch

See [Install Ooblo](installation.md) for the user steps. Test first launch
on a clean Mac account separately from the Cask installation check. A valid
checksum and an intact ad hoc signature do not imply Gatekeeper approval.
Verify that **Connect an account** shows the credential field on a fresh
install, then check account management and inbox visibility with two accounts.

[Homebrew quarantines Cask downloads](https://docs.brew.sh/Homebrew-Security-and-Supply-Chain).
For an unnotarized release, prefer a [Cask caveat](https://docs.brew.sh/Cask-Cookbook#stanza-caveats)
that shows the user how to review the app at first launch. [TapKeys](https://github.com/scharfff/homebrew-tap/blob/main/Casks/tapkeys.rb)
displays instructions. [a-bar](https://github.com/Jean-Tinland/homebrew-a-bar/blob/main/Casks/a-bar.rb)
removes quarantine during installation. Keep that decision with the user for Ooblo.

### Suggested Cask message for ad hoc builds

> Apple has not notarized Ooblo. If macOS blocks the first launch and you trust
> this download, go to System Settings → Privacy & Security, find Ooblo and
> choose Open Anyway.

The current Cask has no such message. If adding it, update both the
[Tap generator](https://github.com/ddupg/homebrew-ddupg/blob/main/scripts/update_ooblo_cask.rb)
and the [local preview](../packaging/ooblo.rb.in). Verify both against the
same ZIP and remove the warning for notarized releases.
