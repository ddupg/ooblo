# Webhook delivery

A rule sends a structured CloudEvent in an HTTP POST with
`Content-Type: application/cloudevents+json`. The destination may use a
bearer token. Store both the URL and the token in Keychain. Use HTTPS or a
loopback address (`localhost`, `127.0.0.1` or `[::1]`) for local tests.
Ooblo declines redirects and ignores response bodies.

```json
{
  "specversion": "1.0",
  "id": "00000000-0000-4000-8000-000000000001",
  "source": "urn:ooblo:github:account-123",
  "type": "io.github.ddupg.ooblo.notification.activity.v1",
  "subject": "example/probe/pull/742",
  "time": "2026-12-22T08:30:00Z",
  "datacontenttype": "application/json",
  "data": {
    "provider": "github",
    "account": "example-user",
    "notification": {
      "id": "456",
      "title": "Example PR",
      "url": "https://github.com/example/probe/pull/742",
      "updated_at": "2026-12-22T08:30:00Z"
    },
    "attributes": {
      "repository": "example/probe",
      "subject_type": "PullRequest",
      "reference": "742",
      "reason": "author"
    }
  }
}
```

Deduplicate on `source` and `id`. The source uses a stable account identifier.
The display name may change. A new observed update to the same thread gets
a new event ID. The timestamp comes from the upstream notification.
The subject, URL and individual provider attributes may be absent.
Consumers should tolerate additional fields. Check the event type before
handling a new version.

The first snapshot establishes a baseline. Subsequent syncs may combine
updates or miss changes that never reached the inbox. Treat event data as
untrusted input. Check current state and permissions before acting.

Up to 128 deliveries can be queued or running. Excess deliveries are
dropped and reported. Up to four rules can send concurrently, one request
per rule at a time. A request has a 15 second timeout. A 2xx response
means accepted. Transient network failures, 5xx and 429 responses can
trigger up to two retries with the same event, after one and two seconds.
Longer Retry-After delays are honored up to five seconds per retry.
Beyond that limit Ooblo stops trying.

The most recent 64 results are kept in memory. Removing an account or
disabling a rule cancels its pending work. Requests already accepted by a
receiver cannot be recalled. There is no replay after restart.
