# Ooblo performance baseline

Run from the repository root in a logged-in macOS desktop session. Use Xcode
26.3 and the Python 3 provided by the developer tools. The benchmark uses local
tools and synthetic data, so it can run offline without GitHub credentials.

```sh
caffeinate -i /usr/bin/python3 -B Benchmarks/run.py
```

The script builds the Release benchmark in `.build/Benchmarks/DerivedData/` and
runs each workload in a fresh process without a debugger. After AppKit starts
and the workload is ready, the script warms up for 10 seconds, samples once per
second for 60 seconds, then stops the process and waits for it to exit. Keep power
conditions consistent and leave the Mac idle during sampling.

| Workload | What runs in the process |
| --- | --- |
| `empty` | AppKit event loop |
| `0` | AppKit event loop and an empty notification snapshot |
| `100` | AppKit event loop and a snapshot of 100 notifications across two synthetic accounts |
| `1000` | AppKit event loop and a snapshot of 1,000 notifications across two synthetic accounts |

`run.py` generates the fixtures deterministically. The 100-notification fixture
contains the first 100 records of the 1,000-notification fixture. Each pair
shares a remote ID and item URL, with account identity and read state stored on
each record. Notification URLs use the reserved domain `example.invalid`.

Snapshots stay in memory for the lifetime of the measured process. The menu bar,
panel, polling, and persistence are disabled for these workloads. The benchmark
entry point is compiled only when explicitly enabled. CPU and wakeup counts
start after warmup. The memory footprint includes startup and decoding memory
that remains resident during sampling.

## Results and comparisons

The script prints a summary and writes `.build/Benchmarks/result.json`. Set
`--output <path>` to keep results from multiple runs. Set `--warmup` and
`--seconds` to change the durations. Use the same settings for runs you plan to
compare. The build log is at `.build/Benchmarks/build.log`.

- **Memory footprint** is the mean of the `ri_phys_footprint` samples, reported
  in bytes in JSON and MiB in the terminal.
- **Single-core CPU usage** is the change in the process's user and system CPU
  time divided by the actual sampling duration. The sampler converts Mach ticks
  to nanoseconds using `mach_timebase_info`. A fully occupied core is 100%.
  [Apple Mach time conversion](https://developer.apple.com/documentation/kernel/mach_timebase_info_data_t)
- **Wakeups** are the changes in `ri_interrupt_wkups` and `ri_pkg_idle_wkups`,
  reported as separate counts.

The sampler reads these counters from outside the app using Darwin's
`proc_pid_rusage`.
[Apple XNU resource counters](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h)

Run `/usr/bin/python3 -B Benchmarks/test_sampler.py` to verify the CPU time
conversion independently.

The [baseline JSON](baseline.json) records the hardware, OS, build identity,
warmup and actual sampling durations, fixture checksums, and results for all
four workloads. Use the same metrics for future measurements of the first panel
opening, idle time after closing, repeated opening and closing, and normal polling.
Report the incremental cost of a second account separately.
