# Preferences

## Read status

The inbox starts with **Unread only**. In **Settings → Inbox**, choose **Read and unread**
to include history for all GitHub accounts or override the default for one
account. History may take until the next sync to appear. The menu bar count
always shows unread notifications.

Opening a notification can mark it as read on GitHub. When macOS accepts a
direct link or a resolved release link, Ooblo requests the change for the
account that received the notification. Your browser may be signed in to a
different account. Ooblo can’t tell whether the page loaded. **Open in inbox**
leaves the notification unchanged.

## System notifications

Enable **Show system notifications** in **Settings → Notifications** and allow Ooblo to send
alerts in macOS. Turning off alerts leaves [webhooks](integrations/webhooks.md)
running.

## Configuration file

Ooblo saves your preferences in `~/.config/ooblo/config.json`. If the
app receives an absolute `XDG_CONFIG_HOME`, it uses
`$XDG_CONFIG_HOME/ooblo/config.json` instead. Quit the app before editing
this UTF-8 file and relaunch to load edits.

Start with `{"version":1}` for the defaults. See the [example](../examples/config.json) and
[JSON Schema](../schemas/config.v1.schema.json).

- `notifications.enabled` controls system alerts and defaults to false.
- `providers` maps provider IDs to inbox preferences. Within each provider,
  `show_read_by_account` maps stable account IDs (strings) to booleans.
  An explicit value takes precedence over `show_read`. Remove an override
  to inherit the provider value. The default is unread only.

If you can’t find the file, change a setting to create it. Ooblo imports older inbox and alert preferences only when the file is missing.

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
