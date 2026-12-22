# Privacy and security

Ooblo talks directly to GitHub.com. The classic token's `notifications` scope
allows reading and updating the notification inbox. Use a separate token for
each account and choose an expiration date. Keep it out of screenshots, logs
and bug reports.

- Ooblo keeps the token and account metadata in macOS Keychain. It uses an
  ephemeral HTTP session with URL caching and cookies disabled. Inbox content
  stays in memory. Browser history is managed by your browser.
- User defaults store display preferences, account identifiers for overrides
  and whether system notifications are enabled.
- System notifications are optional. If enabled, macOS may display the account
  name and a notification title, including a private repository's content.
  For click handling, the system also receives the provider and account IDs.
  A single alert includes the item ID and timestamp. Ooblo looks up the
  destination in the current account snapshot when you click. Summary alerts
  open that account's local inbox without changing read state.
  Check notification previews and Lock Screen settings before enabling alerts.
- Disconnecting removes the local credential, the account's live inbox and its
  display override. Already delivered alerts may remain in Notification Center.
  Clear them there if needed. To invalidate the token at GitHub, delete it in
  [personal access token settings](https://github.com/settings/tokens).

## Reporting a vulnerability

Email the [maintainer](mailto:ddupgs@gmail.com) privately with the affected
version, impact and reproduction steps using synthetic data. Avoid posting
vulnerability details in a public issue. If a token was exposed, revoke it
immediately and reconnect using a new token. Never include the token in a report.
