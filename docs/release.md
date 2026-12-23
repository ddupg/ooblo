# Releasing Ooblo

## Rehearse in GitHub Actions

Run **Release → Run workflow** on `main`. A manual run only uploads the `ooblo-macos` Actions artifact, even if the selected ref is a tag. It contains the universal ZIP, its SHA-256 file, `build-info.txt`, and a preview of `ooblo.rb` pointing at the planned release URL. Check the version, build number, source commit and signature in the build record.

Ooblo uses an ad hoc signature and requires no Apple credentials. Apple has not notarized the app. [Gatekeeper](https://support.apple.com/en-us/102445) may block the downloaded app on first launch, including installations via Homebrew. The release notes include this warning.

## Publish

1. Prepare the version and build number in the Xcode project on `main`. Rehearse and verify the candidate before tagging.
2. Confirm that `ddupg/homebrew-ddupg` has `update-ooblo.yml` on its default branch and set the Ooblo Actions secret `HOMEBREW_DDUPG_DISPATCH_TOKEN`. A fine-grained token needs Contents write and Actions read on the tap.
3. Push a new `vMAJOR.MINOR.PATCH` tag on the reviewed commit. The workflow checks ancestry against `main`, runs the full checks, and requires the tag to match the built app's version. It verifies the ZIP and checks the remote tag against the packaged commit before creating the GitHub Release with generated notes, `Ooblo-<version>-macos.zip` and its `.zip.sha256`.
4. Check the **update-homebrew-tap** job. It sends `ooblo_release_published` with `tag_name`, `version`, `source_repo` and `dispatch_id` in `client_payload`. The tap run title must end in `(<dispatch_id>)`. The job waits up to 20 minutes for that run to succeed.

If the tap fails, the GitHub Release is already public. Inspect the downstream run and the Cask before retrying. Fix the tap or its token and re-run only the failed job. Keep the published tag and assets unchanged.

## Build locally

Use a clean checkout with Xcode 27.3 and run the checks before packaging.

```sh
./scripts/check.sh
./scripts/package.sh
```

The script builds a universal Release app and creates a ZIP, a SHA-256 file, a build record, and a local Cask under a new directory in `.build/Release`. The local Cask uses the candidate on this machine. The script checks the checksum, architectures and signature of a fresh extraction in `verified`.

To preview the Cask with the planned release URL, run `OOBLO_ALLOW_ADHOC_DISTRIBUTION=1 ./scripts/package.sh`. This writes `distribution/ooblo.rb` in the candidate directory without publishing anything.

## Verify installation

- Check the ZIP against its adjacent `.sha256` file with `shasum -a 256 -c` from the candidate directory.
- Extract the ZIP into an empty directory, move the app to an Applications directory, and open it. Check for the menu bar item and open Settings to verify the first connection path. Quit Ooblo before removing the test copy.
- For Homebrew, commit `local/ooblo.rb` to `Casks/ooblo.rb` in a temporary local Git repository. Tap that repository with `brew tap <owner>/<tap> <path>`. If the installed Homebrew requires explicit trust, use `brew trust --cask <owner>/<tap>/ooblo` for the generated Cask. Install it with `brew install --cask --appdir=<test-app-dir> <owner>/<tap>/ooblo`. Check the installed app, then uninstall it with `HOMEBREW_NO_AUTOREMOVE=1 brew uninstall --cask <owner>/<tap>/ooblo` to keep the rehearsal scoped to Ooblo. Remove the temporary tap. [Homebrew Cask Cookbook](https://docs.brew.sh/Cask-Cookbook)
- Verify the uploaded asset against the published Cask's checksum. Repeat both installation methods on a clean Mac account.
- Follow the [first launch instructions](installation.md#first-launch). Check that **Connect an account** opens the token field and that read preferences can be set independently for two accounts.
- Open an unread notification from a test account. After the browser opens, click the menu bar icon again without relaunching Ooblo. Verify that only the original notification was marked as read. Repeat with a release link that requires resolution.
