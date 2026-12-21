# Release inbox verification

## Functional checks

`./scripts/check.sh` exercises the Release build, 18 Swift package tests,
account settings and menu bar behavior. The integrated HTTP fixture authenticates
two accounts, loads a paginated inbox, checks repository and timeline
membership and the expected PR URL, and marks scoped notifications as read.
A failed write leaves that account unread, a retry affects only that account,
and the next poll reconciles both accounts. Other fixtures cover rate limiting,
credential errors, cancellation, and network and wake recovery. The settings
harness also passed against an isolated macOS Keychain service.

## Measurement

This run used Apple M2 Pro (Mac14,10, 32 GiB)
on macOS 15.7.1 with Xcode 26.3 and AC power. The
[recorded run](inbox-release.json) includes the source revision, executable
checksum, fixture checksums and per-phase CPU, wakeups and footprint. The
measured source tree is `525b082740acb1618630d0c3f84fcac996958eee`.

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py --inbox --warmup 5 --seconds 125
```

The Release benchmark uses the app's menu bar and SwiftUI inbox with synthetic
provider sessions and ordinary 60-second polling. The two idle windows cover
125 seconds each. Opening time covers the app's hosting view layout and display
pass. Cycle and mark-read counters include the external command round trip.
The footprint column for cycles shows checkpoints 60 through 100.

| Notifications / accounts | Cold MiB | Cold CPU | Cold wakeups | Cold polls | After close MiB | After close CPU | After close wakeups | After close polls |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 0 / 0 | 9.81 | 0.00198% | 8 / 0 | 0 | 21.59 | 0.00077% | 5 / 0 | 0 |
| 100 / 1 | 10.45 | 0.00103% | 9 / 0 | 2 | 27.56 | 0.00186% | 11 / 0 | 2 |
| 100 / 2 | 10.43 | 0.00353% | 12 / 0 | 4 | 25.99 | 0.00193% | 11 / 0 | 4 |
| 1000 / 2 | 12.62 | 0.00142% | 9 / 0 | 4 | 26.14 | 0.00643% | 16 / 0 | 4 |

CPU is the percentage of one core. Wakeups are interrupt / package idle counts.

| Notifications / accounts | First open | 100 open/close cycles | Late cycle footprint | Synthetic mark read |
| --- | ---: | ---: | ---: | ---: |
| 0 / 0 | 62.7 ms | 53.05 s | 30.69–30.88 MiB | 0 in 0.24 ms |
| 100 / 1 | 173.8 ms | 57.29 s | 42.82–48.24 MiB | 75 in 2.72 ms |
| 100 / 2 | 184.7 ms | 57.62 s | 40.14–42.25 MiB | 75 in 2.30 ms |
| 1000 / 2 | 143.9 ms | 57.74 s | 42.57–42.89 MiB | 100 in 7.42 ms |

Each measured close released its hosting controller before the next open.
The footprint rose during panel use, and the late-cycle values varied by
workload. Attribution of the remaining footprint requires allocation-level
profiling. In an instrumented Release run, all 100 closes left zero inbox
subscribers. Ten additional cycles verified that each open attached a
subscription and every close released it.

An additional 200-cycle run with 100 notifications and two accounts recorded
44.72 MiB after cycle 100 and 47.85 MiB after cycle 200, with a peak checkpoint
of 49.41 MiB at cycle 180. The run used shorter idle windows.
[Cycle follow-up data](inbox-cycle-check.json)

The original M1 process had the same fixture sizes and left the menu bar,
polling and panel disabled. Its recorded mean footprint versus this run's
cold idle was 6.87 → 9.81 MiB at 0 notifications, 7.06 → 10.43 MiB at 100, and
8.09 → 12.62 MiB at 1,000. These measurements include different features and
sampling durations.
[M1 data](baseline.json)

At a constant 100 notifications, the two-account case differed from the
one-account case by −0.03 MiB before opening and −1.57 MiB after closing.
Those differences describe one pair of runs. For one account, the mean was
10.45 MiB cold and 27.56 MiB after closing, against a 20 MiB challenge target.
The higher mean CPU reading was 0.00186% against a 0.05% target.

## Release assessment

The fixture tests support preparing a local candidate. Live GitHub traffic,
credential behavior against real accounts, and OS delivery of notifications
after user permission are outside these measurements. Developer ID signing and
Gatekeeper verification are part of the distribution rehearsal.
