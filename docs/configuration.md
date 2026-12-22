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

## Integration rules

The optional `integrations` array defaults to empty. See the
[example](../examples/integrations.json). Keep each rule ID unique. A rule
requires an explicit provider and stable account ID, including when a provider
has only one account. Renaming an account has no effect on matching.
`destination.endpoint` identifies a credential in Keychain. Never put a
webhook URL or token in the JSON file.

All conditions must match. Values in one condition are alternatives.
An empty filter list selects all new activity for that account. Text matches
are case-sensitive and support `equals`, `contains`, `starts_with` and
`ends_with`. Choice fields use `in` with one or more values.

| Field | Accepted values |
| --- | --- |
| `title` | Text from any provider |
| `repository` | GitHub owner and repository, such as `example/probe` |
| `reference` | GitHub object number as text without the leading # |
| `subject_type` | `Issue`, `PullRequest`, `Discussion`, `Commit`, `WorkflowRun`, `Release` |
| `reason` | `agent_session_finished`, `approval_requested`, `assign`, `author`, `ci_activity`, `comment`, `invitation`, `manual`, `member_feature_requested`, `mention`, `review_requested`, `security_advisory_credit`, `security_alert`, `state_change`, `subscribed`, `team_mention` |

[GitHub's notification reason](https://docs.github.com/en/rest/activity/notifications#about-notification-reasons)
can change over time. For example, a thread you authored may later arrive
with reason `mention`. To catch more updates, omit the reason filter and
verify the latest state in the receiving workflow.

A missing value fails its condition. Unknown fields, unsupported operators,
empty choices, unavailable providers and unsupported event versions keep
the affected rule inactive. They remain in the file for repair. Only
`event_version` 1 and destination type `webhook` are currently supported.
Structural errors such as duplicate rule IDs invalidate the file.
