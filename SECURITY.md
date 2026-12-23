# Privacy and security

Ooblo syncs directly with GitHub.com. The classic token's `notifications` scope
allows reading and updating the notification inbox. Use a separate token for
each account and choose an expiration date. Keep it out of screenshots, logs
and bug reports.

## What Ooblo stores

- Ooblo stores GitHub tokens and account details in macOS Keychain. Webhook
  URLs and optional bearer tokens are stored separately in Keychain.
- The [configuration file](docs/configuration.md#configuration-file) can
  include account IDs, rule names, filter values and repository names. Check
  it for private information before sharing it.
- Ooblo holds the inbox and recent delivery results in memory. Your browser
  manages its own history when you open a link.

## What can be shared

- **System notifications** can show the account name and a private thread
  title on the Lock Screen. macOS also receives the identifiers needed to
  open the notification. Review your notification preview settings.
- **Webhooks** send matching activity to the destination you choose. The
  [payload](docs/integrations/webhooks.md#event-format) can include private
  titles, links, repository names and account identifiers. An empty filter
  list matches every new update for the account. Limit the scope in Ooblo
  before enabling a rule. Turning off macOS alerts does not stop webhooks.

## Disconnect an account

Disconnecting removes the GitHub token from Keychain, clears the account’s
local inbox and removes its read preference override. Its webhook rules
remain configured and can resume if you reconnect the same account.
Delete rules you no longer need in **Settings → Integrations**.
Disconnecting cannot recall delivered requests or clear alerts already in
Notification Center.

To revoke a GitHub token, delete it in
[personal access token settings](https://github.com/settings/tokens).

## Reporting a vulnerability

Email the [maintainer](mailto:ddupgs@gmail.com) privately with the affected
version, impact and reproduction steps using synthetic data. Avoid posting
vulnerability details in a public issue. If a token was exposed, revoke it
immediately and reconnect using a new token. Never include the token in a report.
