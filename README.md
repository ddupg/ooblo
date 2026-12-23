<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Design/wordmark-dark.svg">
    <img src="Design/wordmark.svg" width="244" alt="Ooblo">
  </picture>
</p>

<p align="center">
  <strong>A lightweight GitHub inbox for the macOS menu bar.</strong><br>
  Track mentions and review requests across accounts. Send updates to your agent.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="docs/installation.md#connect-github">Connect GitHub</a> ·
  <a href="#automate-with-webhooks">Webhooks</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/inbox-dark.png">
    <img src="docs/inbox.png" width="414" alt="Ooblo showing mentions and review requests grouped by repository across work and personal accounts">
  </picture>
</p>

## Install

Ooblo runs natively on Apple Silicon and Intel Macs with macOS 14 or later.

```sh
brew install --cask ddupg/ddupg/ooblo
```

You can also [download the ZIP](https://github.com/ddupg/ooblo/releases/latest). For Homebrew prompts and ZIP verification, see the [installation guide](docs/installation.md).

Apple has not notarized the app. If macOS blocks it, see [First launch](docs/installation.md#first-launch).

Click the eyes in the menu bar and [connect a GitHub.com account](docs/installation.md#connect-github).

## Manage your inbox

- Switch between work and personal accounts or see them together.
- Filter by mentions or review requests, then group threads by repository.
- Mark one thread, a selection or an entire group as read on GitHub.
  [Opening a thread can also mark it as read.](docs/configuration.md#read-status)

## Automate with webhooks

Ask your agent to summarize new review comments on your pull requests.
In **Settings → Integrations**, choose an account and filter by repository
and notification type. You don’t need to install a GitHub App on the repository.

While Ooblo runs, it forwards matching inbox updates to your webhook.
The agent can then fetch the latest comments from GitHub. Changes that
never reach your inbox won’t trigger a webhook.

[Set up a webhook](docs/integrations/webhooks.md) · [Connect Orca](docs/integrations/orca.md) · [Filter reference](docs/configuration.md#integration-rules)

---

[Preferences](docs/configuration.md) · [Privacy](SECURITY.md) · [Contributing](CONTRIBUTING.md) · [MIT License](LICENSE)
