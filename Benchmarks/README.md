# Ooblo performance baseline

Run from the repository root in a logged-in macOS desktop session. Use Xcode 27.3 and the Python 3 provided by the developer tools. The benchmark uses local tools and synthetic data, so it can run offline without GitHub credentials.

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py
```

The script builds the Release benchmark in `.build/Benchmarks/DerivedData/` and runs each workload in a fresh process without a debugger. After AppKit starts and the workload is ready, the script warms up for 10 seconds, samples once per second for 60 seconds, then stops the process and waits for it to exit. Keep power conditions consistent and leave the Mac idle during sampling.

| Workload | What runs in the process |
| --- | --- |
| `empty` | AppKit event loop |
| `0` | AppKit event loop and an empty notification snapshot |
| `100` | AppKit event loop and a snapshot of 100 notifications across two synthetic accounts |
| `1000` | AppKit event loop and a snapshot of 1,000 notifications across two synthetic accounts |

`run.py` generates the fixtures deterministically. The 100-notification fixture contains the first 100 records of the 1,000-notification fixture. Each pair shares a remote ID and item URL, with account identity and read state stored on each record. Notification URLs use the reserved domain `example.invalid`.

Snapshots stay in memory for the lifetime of the measured process. The menu bar, panel, polling, and persistence are disabled by default. The benchmark entry point is compiled only when explicitly enabled. CPU and wakeup counts start after warmup. The memory footprint includes startup and decoding memory that remains resident during sampling.

## Results and comparisons

The script prints a summary and writes `.build/Benchmarks/result.json`. Set `--output <path>` to keep results from multiple runs. Set `--warmup` and `--seconds` to change the durations. Use the same settings for runs you plan to compare. The build log is at `.build/Benchmarks/build.log`.

- **Memory footprint** is the mean of the `ri_phys_footprint` samples, reported in bytes in JSON and MiB in the terminal.
- **Single-core CPU usage** is the change in the process's user and system CPU time divided by the actual sampling duration. The sampler converts Mach ticks to nanoseconds using `mach_timebase_info`. A fully occupied core is 100%. [Apple Mach time conversion](https://developer.apple.com/documentation/kernel/mach_timebase_info_data_t)
- **Wakeups** are the changes in `ri_interrupt_wkups` and `ri_pkg_idle_wkups`, reported as separate counts.

The sampler reads these counters from outside the app using Darwin's `proc_pid_rusage`. [Apple XNU resource counters](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h)

Run `/usr/bin/python3 -B Benchmarks/test_sampler.py` to verify the CPU time conversion independently.

The original Xcode 26.3 results are historical. The [baseline JSON](baseline.json) records the hardware, OS, build identity, warmup and actual sampling durations, fixture checksums, and results for all four workloads. Use the same metrics for future measurements of the first panel opening, idle time after closing, repeated opening and closing, and normal polling. Report the incremental cost of a second account separately.

## Menu bar comparison

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py --menu-bar --output .build/Benchmarks/menu-bar.json
```

This uses the same fixtures, warmup, and sampler with the status item visible and its popover disabled so clicks cannot change the measured workload. The fixture's unread items contribute to the global count across both synthetic accounts. Animations, polling, and persistence are inactive during sampling.

The [initial menu bar results](menu-bar.json) used an interactive status item on the same Mac (Apple M2 Pro, macOS 15.7.1) as the [baseline](baseline.json). Both runs used 10 seconds of warmup and about 60 seconds of sampling per workload. Each metric shows the baseline without the status item first and the interactive menu bar result second.

| Workload | Footprint (MiB) | Single-core CPU | Interrupt wakeups | Package idle wakeups |
| --- | ---: | ---: | ---: | ---: |
| Empty app | 6.329 → 9.458 | 0.001554% → 0.005900% | 3 → 6 | 0 → 0 |
| 0 notifications | 6.871 → 10.503 | 0.006283% → 0.059028% | 4 → 44 | 0 → 1 |
| 100 notifications | 7.060 → 10.129 | 0.003066% → 0.010997% | 3 → 11 | 0 → 1 |
| 1,000 notifications | 8.093 → 11.185 | 0.004099% → 0.002358% | 3 → 3 | 0 → 0 |

Repeating the zero-notification workload with the same executable and fixture gave 9.681 MiB, 0.002720% single-core CPU, 3 interrupt wakeups, and 0 package idle wakeups over 60.004 seconds. The initial wakeup spike did not recur.

A later interactive run recorded 79 and 92 interrupt wakeups at 100 and 1,000 notifications, respectively. The runner now disables the popover to control for interactions during sampling. The [30-second results](menu-bar-popover-disabled.json) use the same fixtures and warmup.

| Notifications | Footprint (MiB) | Single-core CPU | Interrupt wakeups | Package idle wakeups |
| --- | ---: | ---: | ---: | ---: |
| 100 | 10.870 | 0.005617% | 4 | 0 |
| 1,000 | 11.502 | 0.043040% | 13 | 0 |

## Integrated inbox

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py --inbox \
    --warmup 5 --seconds 125 --output .build/Benchmarks/inbox.json
```

The menu bar stays subscribed throughout the run. Each panel starts empty and uses an isolated, unread-only preference. First open includes receiving a snapshot and laying out its content or empty state. The timing ends after the window display request and does not measure a physical click or a display refresh. Each close waits for the panel subscription to disappear while the menu bar remains active. Older results used a preloaded snapshot with read items included.

The integrated benchmark loads the same deterministic fixtures through in-memory provider sessions and uses the real menu bar and inbox panel. It measures idle before and after the first open, then opens and closes the popover 100 times and marks up to 100 unread notifications as read. Each close checks that the hosting controller and snapshot subscription are released. The single-account workload uses the same total of 100 notifications as the dual-account workload. [Inbox performance results](inbox-release.md)

Use `--scenario 100 --cycles 200 --seconds 15` to examine a longer series of open and close cycles with short idle windows. The 125-second command above captures at least two normal fixture polling periods in each idle window for each configured account.

## GitHub sync diagnostics

For real pagination costs, run a Debug build and filter the local Console by subsystem `io.github.ddupg.Ooblo` and category `GitHubSync` with debug messages visible. Each poll reports a random session ID, read scope, whether a write was attempted since the last completed poll, completion, the first accepted HTTP status (zero if none), accepted response count, decoded body bytes and elapsed time. Counts include a 304 response. They exclude authentication requests, failed responses and HTTP overhead. No tokens, account IDs, URLs or notification content are logged. Release builds omit these diagnostics.

## Webhook delivery

Run `/usr/bin/python3 -B Benchmarks/webhooks.py` for a foreground panel comparison. Add `--background` to measure bulk mark-read instead of opening the panel. The scripts write `webhooks.json` or `webhooks-background.json` under `.build/Benchmarks`. Use a logged-in, unlocked desktop for panel timing.

Each case starts a fresh Release process with 100 synthetic notifications across two accounts. After three seconds of warmup the external sampler takes an idle reading for ten seconds and a second ten-second sample including the inbox action. The burst and retry cases inject activity from the work account directly into the queue at the start of the second sample. The receiver is a loopback HTTP server in the sampler process. This tests local matching, encoding, URLSession and retry scheduling without Keychain lookups or upstream traffic.

One background run produced the following results. Memory is mean physical footprint, CPU is percent of one core and wakeups are interrupt counts. Package idle wakeups and extra provider polls were zero in all action windows. Each action marked 75 notifications read.

| Action window | MiB | CPU | Wakeups | Mark time | POSTs |
| --- | ---: | ---: | ---: | ---: | ---: |
| No rule | 19.61 | 0.307% | 22 | 27.56 ms | 0 |
| Enabled, no events | 19.68 | 0.235% | 21 | 12.80 ms | 0 |
| 32 events, HTTP 202 | 21.25 | 1.065% | 12 | 21.35 ms | 32 |
| One event, HTTP 503 | 20.14 | 0.514% | 26 | 19.48 ms | 3 |

During the separate idle sample, the no-rule and enabled cases measured 19.34 and 19.54 MiB, 0.032% and 0.037% CPU, and 7 and 9 interrupt wakeups. These are short single observations. They cannot establish a speedup or long-term energy impact. Foreground panel latency was not measured in this run.


### Visible author lookups

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py --inbox --authors \
    --scenario 10000 --warmup 1 --seconds 62 --cycles 10 \
    --output .build/Benchmarks/inbox-authors.json
```

The fixture returns synthetic authors after a 150 ms delay for each provider
batch. The report records the time until the first inbox snapshot is laid out,
the batches and subjects for the first open, reopen, and one viewport of
scrolling, and author and poll counts with the panel closed. Omit `--authors`
for the same fixture without deferred author details.
