# Install Ooblo on macOS

Ooblo runs on Apple Silicon and Intel Macs with macOS 14 or later. The
[0.1.0 release](https://github.com/ddupg/ooblo/releases/tag/v0.1.0) is ad hoc
signed and has not been notarized by Apple. macOS may block the first launch
even after Homebrew reports a successful installation.

## Install with Homebrew

```sh
brew install --cask ddupg/ddupg/ooblo
```

If Homebrew asks you to trust the third-party Cask, review
[the Cask](https://github.com/ddupg/homebrew-ddupg/blob/main/Casks/ooblo.rb)
and its download URL first. If you trust it, run
`brew trust --cask ddupg/ddupg/ooblo` and retry the installation. This grants
Homebrew permission to load the Cask. macOS checks the app separately.

If Homebrew reports an existing app at `/Applications/Ooblo.app`, quit Ooblo
and check `brew list --cask --versions ooblo`. If Homebrew has no record of it,
move the old app out of Applications before retrying. Keep your account settings
and Keychain entries. Removing them is unnecessary for an upgrade.

## Install from a release ZIP

Download the ZIP and its matching `.zip.sha256` file from the same
[release](https://github.com/ddupg/ooblo/releases). In the download directory,
check the archive before opening it. For 0.1.0, run

```sh
shasum -a 256 -c Ooblo-0.1.0-macos.zip.sha256
```

Stop if the check fails. A match confirms the archive matches the published
checksum. It does not verify the publisher's identity or scan for malware.
Extract the ZIP and move `Ooblo.app` to Applications.

## First launch

Open Ooblo from Applications. Look for the eyes in the menu bar.

If macOS says Apple cannot verify Ooblo is free of malware, proceed only if
you trust the source and have verified the download.

1. Dismiss the warning with **Done**.
2. Go to **System Settings → Privacy & Security**. Scroll to **Security**.
3. Find the message naming **Ooblo** and click **Open Anyway**. If it is
   missing, try opening Ooblo from Applications again, then return here.
4. Authenticate if prompted and confirm **Open**. This exception applies to
   Ooblo. An update may prompt you again.

If the warning says the app **will damage your computer** or is **damaged**,
stop. Follow [Apple's safety guidance](https://support.apple.com/en-us/102445).
Do not disable Gatekeeper.

## Check the installed build

```sh
brew list --cask --versions ooblo
plutil -extract CFBundleVersion raw /Applications/Ooblo.app/Contents/Info.plist
```

The public 0.1.0 build is **2**. An earlier candidate also reports 0.1.0 but
has build number **1**. Quit any running copy and open the installed app from
Applications. The published build 2 has **General** and **Integrations** in Settings.

For later Homebrew updates, run `brew upgrade --cask ddupg/ddupg/ooblo`.

## Connect an account (upcoming release)

The new sidebar is not included in the public 0.1.0 release. Hover over the
version in the sidebar to see the build number.

Choose **Connect an account** in the empty inbox or **Settings → Accounts**.
With one provider, the connection action
opens the token field directly. With several providers, use the **Add** button
under the service you want. For GitHub, use the link next to the field to
create a classic personal access token with the `notifications` scope. Paste
it into Ooblo and select **Connect**. Ooblo stores the token in Keychain.

<img src="account-setup.png" alt="GitHub token field in Accounts" width="720">

- **Accounts** groups connections by provider. Reconnect or disconnect the
  specific account here.
- **Inbox** sets the default read visibility for each supported provider.
  An individual account can override it or inherit it with **Use default**.
- **Notifications** controls system alerts on this Mac.
- **Integrations** controls webhook delivery separately. Choose **Add Webhook**,
  select the source account if there are several, and follow the
  [Orca example](integrations/orca.md).

If 0.1.0 shows two GitHub inbox headings and no account controls, the window
has a rendering issue. Reinstalling the same build or creating another token
will not restore the controls.
