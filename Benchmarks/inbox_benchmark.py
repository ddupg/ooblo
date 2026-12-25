"""Release inbox measurements driven with the same external probe as the offline baseline."""

import ctypes
import hashlib
import json
import os
import subprocess
import time


SCENARIOS = (("0", 0, 0), ("100", 100, 2), ("1000", 1000, 2), ("single-100", 100, 1))
LARGE_SCENARIO = ("10000", 10000, 2)


def measurement_inputs(baseline_rows, accounts):
    if accounts == 1:
        for index, row in enumerate(baseline_rows, 1):
            row["accountID"] = "work"
            row["remoteID"] = str(index)
            row["url"] = f"https://example.invalid/{row['repository']}/pull/{index}"
    return json.dumps(baseline_rows, separators=(",", ":")).encode("utf-8")


def wait_for_reply(process, log, marker, offset=0, timeout=30):
    deadline = time.monotonic() + timeout
    while process.poll() is None and time.monotonic() < deadline:
        for line in log.read_text(errors="replace").splitlines()[offset:]:
            if line.startswith("ooblo-benchmark-error"):
                raise RuntimeError(line)
            if line == marker or line.startswith(marker + " "):
                return line.removeprefix(marker).strip()
        time.sleep(0.01)
    raise RuntimeError(f"Ooblo did not report {marker}:\n{log.read_text(errors='replace')}")


def request(process, log, command):
    offset = len(log.read_text(errors="replace").splitlines())
    process.stdin.write((command + "\n").encode("ascii"))
    process.stdin.flush()
    return wait_for_reply(process, log, f"ooblo-benchmark-ok {command}", offset)


def counters(probe, pid, sample_type):
    sample = sample_type()
    error = probe(pid, ctypes.byref(sample))
    if error:
        raise OSError(error, f"proc_pid_rusage({pid}): {os.strerror(error)}")
    return sample


def author_counts(process, log):
    return tuple(map(int, request(process, log, "authors").split()))


def author_delta(before, after):
    return {"batches": after[0] - before[0], "subjects": after[1] - before[1]}


def idle(process, log, probe, seconds, measure, authors=False):
    before = int(request(process, log, "polls"))
    start_authors = author_counts(process, log) if authors else None
    result = measure(probe, process.pid, seconds)
    if start_authors is not None:
        result.update(author_delta(start_authors, author_counts(process, log)))
        if result["batches"]:
            raise RuntimeError("Author requests ran with the inbox closed")
    result["provider_polls"] = int(request(process, log, "polls")) - before
    return result


def run_scenario(app, probe, sample_type, measure, summarize, fixture, directory, scenario, args):
    workload, count, accounts = scenario
    data = measurement_inputs(json.loads(fixture(count)), accounts)
    path = directory / f"inbox-{workload}.json"
    path.write_bytes(data)
    log = directory / f"inbox-{workload}.log"
    with log.open("wb") as stream:
        process = subprocess.Popen(
            [str(app), "--benchmark-inbox", str(path)],
            stdin=subprocess.PIPE, stdout=stream, stderr=subprocess.STDOUT,
            env={**os.environ, "OOBLO_BENCHMARK_AUTHORS": str(int(args.authors))},
        )
    try:
        wait_for_reply(process, log, f"ooblo-benchmark-ready {count}")
        time.sleep(args.warmup)
        print(f"{workload}: cold idle ({args.seconds}s)", flush=True)
        before = idle(process, log, probe, args.seconds, measure, args.authors)
        def observe():
            return time.monotonic_ns(), counters(probe, process.pid, sample_type)

        def measured_command(command):
            first = observe()
            result = request(process, log, command)
            return result, summarize([first, observe()])

        authors = {}
        open_seconds, opened = measured_command("open")
        if args.authors:
            time.sleep(0.5)
            first = author_counts(process, log)
            authors["first_open"] = author_delta((0, 0), first)
            if count and not first[0]:
                raise RuntimeError("Opening the inbox did not start an author batch")
        close_seconds, closed = measured_command("close")

        print(f"{workload}: idle after closing ({args.seconds}s)", flush=True)
        after = idle(process, log, probe, args.seconds, measure, args.authors)
        if args.authors:
            reopened, _ = measured_command("open")
            time.sleep(0.5)
            warm = author_counts(process, log)
            authors["reopen"] = {"app_seconds": float(reopened), **author_delta(first, warm)}
            if count >= 100:
                request(process, log, "scroll")
                time.sleep(0.5)
                authors["scroll"] = author_delta(warm, author_counts(process, log))
            request(process, log, "close")
        cycle_samples = []
        cycle_points = [observe()]
        for cycles in range(10, args.cycles + 1, 10):
            seconds = float(request(process, log, "cycle"))
            point = observe()
            cycle_points.append(point)
            cycle_samples.append({
                "completed_cycles": cycles,
                "last_10_seconds": seconds,
                "footprint_bytes": point[1].footprint_bytes,
            })
        mark_status, mark_metrics = measured_command("mark")
        marked, mark_seconds = mark_status.split()
        print(
            f"{workload}: {before['mean_footprint_bytes'] / 2**20:.2f} → "
            f"{after['mean_footprint_bytes'] / 2**20:.2f} MiB, "
            f"{before['provider_polls']} / {after['provider_polls']} polls, {args.cycles} cycles",
            flush=True,
        )
        return {
            "workload": workload, "notifications": count, "accounts": accounts,
            "fixture_sha256": hashlib.sha256(data).hexdigest(),
            "cold_idle": before,
            "first_open": {"app_seconds": float(open_seconds), **opened},
            "first_close": {"app_seconds": float(close_seconds), **closed},
            "after_close_idle": after,
            **({"author_lookups": authors} if args.authors else {}),
            "popover_cycles": {"checkpoints": cycle_samples, **summarize(cycle_points)},
            "bulk_mark_read": {"notifications": int(marked), "app_seconds": float(mark_seconds), **mark_metrics},
        }
    finally:
        process.stdin.close()
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
