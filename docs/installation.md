# Install and set up Ooblo

Ooblo requires macOS 14 or later on Apple Silicon or Intel. Use [Homebrew](#install-with-homebrew) or [download a ZIP](#install-from-a-zip), then [open Ooblo](#first-launch) and [connect GitHub](#connect-github).

## Install with Homebrew

```sh
brew install --cask ddupg/ddupg/ooblo
```

If Homebrew asks you to trust a third-party cask, review [the cask and its download URL](https://github.com/ddupg/homebrew-ddupg/blob/main/Casks/ooblo.rb). If you trust the source, run `brew trust --cask ddupg/ddupg/ooblo` and retry. macOS checks the app separately on first launch.

If Homebrew reports an existing `/Applications/Ooblo.app`, quit Ooblo and run `brew list --cask --versions ooblo`. If the app was installed manually, move that copy out of Applications before retrying. Keep your settings and Keychain entries.

To update a Homebrew installation, quit Ooblo and run `brew upgrade --cask ddupg/ddupg/ooblo`.

## Install from a ZIP

Download the macOS ZIP and its matching `.zip.sha256` file from the same [GitHub release](https://github.com/ddupg/ooblo/releases/latest). Put both files in an empty folder, then run this command from that folder.

```sh
shasum -a 256 -c Ooblo-*-macos.zip.sha256
```

Stop if the check fails. An `OK` result confirms that the ZIP matches the published checksum. It cannot verify the publisher’s identity.

Extract the ZIP and move `Ooblo.app` to Applications.

## First launch

Open Ooblo from Applications. Click the eyes in the menu bar to open the inbox.

Apple has not notarized Ooblo. If macOS says Apple cannot verify that Ooblo is free of malware, proceed only if you trust the download.

1. Dismiss the warning and open **System Settings → Privacy & Security**.
2. Under **Security**, find the message naming Ooblo and click **Open Anyway**. If the message is missing, try opening Ooblo again and return here.
3. Authenticate if prompted and confirm **Open**. The exception applies to Ooblo.

If macOS says the app **will damage your computer** or **is damaged**, stop and follow [Apple’s safety guidance](https://support.apple.com/en-us/102445).

## Connect GitHub

1. Click **Connect an account** in the empty inbox. To add another account, open the account menu in the inbox and choose **Add account**.
2. In your browser, sign in to the GitHub.com account you want to connect. [Create a classic personal access token](https://github.com/settings/tokens/new?scopes=notifications) with the [`notifications` scope](https://docs.github.com/en/rest/activity/notifications). This lets Ooblo read notifications and mark them as read.
3. Paste the token into Ooblo and click **Connect**. Ooblo saves it in macOS Keychain. Use a separate token for each account.

PR and issue authors are available with the classic token's `public_repo` scope for public repositories or `repo` scope for private repositories.

When a token expires, open **Settings → Accounts** and click **Reconnect** next to that account.

<img src="account-setup.png" alt="GitHub token field in the Accounts pane" width="720">

See [read status and preferences](configuration.md), [webhook setup](integrations/webhooks.md) and [what Ooblo stores](../SECURITY.md).
