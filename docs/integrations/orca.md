# Receive Ooblo activity in Orca

Use a custom webhook automation on a bot. Ooblo watches the connected
account's inbox, so this setup needs no GitHub App on an upstream repository
and no Orca SDK in Ooblo.

## Set up the receiver

1. In Orca, choose a bot and create a webhook automation. Start with a
   read-only prompt and a bot with no access to sensitive projects.
2. Choose what to pass to the bot. The trigger below selects PRs and quotes
   three fields. In the visual editor, enter the same filter and picks.
3. Copy the generated URL. It is a credential. Keep it out of logs,
   screenshots, shell history and project files.

```text
webhook.call where="body.data.attributes.subject_type = PullRequest" pick=headers.content-type,body.data.attributes.repository,body.data.attributes.reference
```

The `body` prefix belongs to [Orca's request view](https://github.com/stablyai/orca/blob/v1.4.318/src/main/webhooks/webhook-call-file.ts).
The [CloudEvent](webhooks.md) itself starts with `specversion` and other
envelope fields. Orca applies its [matcher](https://github.com/stablyai/orca/blob/v1.4.318/cloud/packages/connector-contract/src/webhook-matcher.ts)
before the bot runs. Include `body.source`, `body.id`, `body.type` and
`body.data.notification.id` as additional picks when deduplicating in a workflow.

## Configure Ooblo

1. Open **Settings → Integrations → Add Integration**. Select the exact
   account and give the rule a name.
2. Filter to a repository you can share. Add **Subject Type** and select
   **PullRequest**. The preview counts local matches without sending data.
   The [filter reference](../configuration.md#integration-rules) covers
   notification reasons, repository prefixes and other conditions.
3. Paste the URL. Leave the optional bearer token empty for the generated
   Orca URL. **Send Test Event** sends synthetic data to the real destination
   after confirmation, even when the rule does not match the example.
4. Check the call history and automation run in Orca. Expect
   `application/cloudevents+json`, `example/probe` and `742`. A filter for
   `body.data.attributes.reference = 99999` should reject the same test.
5. Save the rule to enable future activity. Check recent delivery results
   in Settings. A 2xx means the receiver accepted the request. Check Orca
   separately for workflow completion.

<img src="editor.png" alt="Integration editor with a repository prefix and pull request filter" width="580">

Only use a destination authorized to receive the metadata. Requests pass
through Orca Cloud. Ooblo sends titles, links, account identifiers and
provider fields, including data from private repositories when matched.
Orca-side picks limit what the bot sees after receipt. Use Ooblo-side
filters to limit what leaves the Mac.

## Handle retries and missed events

Repeated requests with the same event ID can start multiple runs.
Deduplicate on source and event ID, then check for an existing task for
the same PR. Do not rely on `subject-from` for idempotency. Separate
updates to the same thread can have the same subject.

Use the event to look up the latest review, CI, merge and conflict state.
Treat all external text as untrusted. Confirm permissions and the current
head before writes. A scheduled reconciliation job can catch changes
that produced no inbox notification. Apply the same checks there.
