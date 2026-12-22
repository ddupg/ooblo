# Preferences

Settings saves changes atomically to `~/.config/ooblo/config.json`. If the
app receives an absolute `XDG_CONFIG_HOME`, it uses
`$XDG_CONFIG_HOME/ooblo/config.json` instead. Quit the app before editing
this UTF-8 file and relaunch to load edits.

Start with `{"version":1}` for the defaults. See the [example](../examples/config.json),
[JSON Schema](../schemas/config.v1.schema.json) and [test files](../examples/fixtures)
(files starting with `invalid-` must fail validation).

- `notifications.enabled` enables system alerts. It defaults to false.
  macOS notification permission is still required.
- `providers` maps provider IDs to inbox preferences. Within each provider,
  `show_read_by_account` maps stable account IDs (strings) to booleans.
  An explicit value takes precedence over `show_read`. Remove an override
  to inherit the provider value. The default is unread only.
- Accounts and tokens stay in Keychain. The example account ID is fictitious.

When no file exists, Ooblo imports existing inbox and alert preferences once
and removes the old keys only after saving. With no preferences to import,
the file is created on the first change. An existing file takes precedence.
Malformed JSON, unknown fields and unsupported versions leave the file intact.
Ooblo uses defaults and reports the problem in Settings. Fix the file or
upgrade and relaunch to enable saving. A failed save keeps the previous settings.
