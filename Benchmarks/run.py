"""Build Ooblo and measure offline workloads from outside the app."""

import argparse
import ctypes
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import platform
import subprocess
import tempfile
import time

from inbox_benchmark import LARGE_SCENARIO, SCENARIOS, run_scenario


BENCHMARKS = Path(__file__).resolve().parent
ROOT = BENCHMARKS.parent
BUILD = ROOT / ".build" / "Benchmarks"
PRODUCTS = BUILD / "DerivedData" / "Build" / "Products" / "Release"
APP = PRODUCTS / "Ooblo.app" / "Contents" / "MacOS" / "Ooblo"


class Sample(ctypes.Structure):
    _fields_ = [
        ("footprint_bytes", ctypes.c_uint64),
        ("cpu_ns", ctypes.c_uint64),
        ("interrupt_wakeups", ctypes.c_uint64),
        ("package_idle_wakeups", ctypes.c_uint64),
    ]


def build():
    log = BUILD / "build.log"
    print(f"Building Release benchmark (log: {log})", flush=True)
    with log.open("w") as stream:
        result = subprocess.run(
            ["xcodebuild", "-project", "Ooblo.xcodeproj", "-scheme", "Ooblo",
             "-configuration", "Release", "-destination", "platform=macOS,arch=" + platform.machine(),
             "-derivedDataPath", str(BUILD / "DerivedData"), "-disableAutomaticPackageResolution",
             "CODE_SIGNING_ALLOWED=NO", "SWIFT_ACTIVE_COMPILATION_CONDITIONS=OOBLO_BENCHMARK",
             "build"],
            cwd=ROOT, stdout=stream, stderr=subprocess.STDOUT,
        )
    if result.returncode != 0:
        raise RuntimeError(f"Release build failed. See {log}")


def load_probe(directory):
    library = directory / "sample.dylib"
    subprocess.run(["xcrun", "clang", "-O2", "-Wall", "-Wextra", "-Werror", "-dynamiclib",
                    str(BENCHMARKS / "sample.c"), "-o", str(library)], check=True)
    probe = ctypes.CDLL(str(library)).sample_process
    probe.argtypes = [ctypes.c_int, ctypes.POINTER(Sample)]
    probe.restype = ctypes.c_int
    return probe


def fixture(count):
    rows = []
    for index in range(count):
        item = index // 2 + 1
        repository = f"example/project-{item % 20:02d}"
        rows.append({
            "accountID": "personal" if index % 2 == 0 else "work",
            "remoteID": str(item),
            "repository": repository,
            "title": f"Update documentation and tests for change {item:04d}",
            "url": f"https://example.invalid/{repository}/pull/{item}",
            "updatedAt": f"2026-01-01T{item // 3600:02d}:{item // 60 % 60:02d}:{item % 60:02d}Z",
            "reason": ("mention", "review_requested", "subscribed")[index % 3],
            "unread": index % 4 != 0,
        })
    return json.dumps(rows, separators=(",", ":")).encode("utf-8")


def wait_until_ready(process, log, workload):
    expected = f"ooblo-benchmark-ready {workload}"
    deadline = time.monotonic() + 30
    while process.poll() is None and time.monotonic() < deadline:
        if expected in log.read_text(errors="replace").splitlines():
            return
        time.sleep(0.05)
    raise RuntimeError(f"Ooblo did not report ready for {workload}:\n{log.read_text(errors='replace')}")


def measure(probe, pid, seconds):
    samples = []
    start = time.monotonic_ns()
    for index in range(seconds + 1):
        remaining = start + index * 1_000_000_000 - time.monotonic_ns()
        if remaining > 0:
            time.sleep(remaining / 1_000_000_000)
        sample = Sample()
        error = probe(pid, ctypes.byref(sample))
        if error:
            raise OSError(error, f"proc_pid_rusage({pid}): {os.strerror(error)}")
        samples.append((time.monotonic_ns(), sample))

    return summarize(samples)


def summarize(samples):
    first_time, first = samples[0]
    last_time, last = samples[-1]
    elapsed_ns = last_time - first_time
    return {
        "sample_seconds": round(elapsed_ns / 1_000_000_000, 6),
        "sample_count": len(samples),
        "mean_footprint_bytes": round(sum(sample.footprint_bytes for _, sample in samples) / len(samples)),
        "single_core_cpu_percent": round(100 * (last.cpu_ns - first.cpu_ns) / elapsed_ns, 6),
        "interrupt_wakeups": last.interrupt_wakeups - first.interrupt_wakeups,
        "package_idle_wakeups": last.package_idle_wakeups - first.package_idle_wakeups,
    }


def run_workload(probe, directory, count, args):
    workload = "empty" if count is None else str(count)
    command = [str(APP), "--benchmark"]
    if args.menu_bar:
        command.append("--menu-bar")
    result = {"workload": workload, "notifications": count, "accounts": 2 if count else 0}
    if count is not None:
        data = fixture(count)
        path = directory / f"notifications-{workload}.json"
        path.write_bytes(data)
        command.append(str(path))
        result["fixture_sha256"] = hashlib.sha256(data).hexdigest()

    print(f"Measuring {workload} ({args.warmup}s warmup, {args.seconds}s sampling)", flush=True)
    log = directory / f"ooblo-{workload}.log"
    with log.open("wb") as stream:
        process = subprocess.Popen(command, stdout=stream, stderr=subprocess.STDOUT)
    try:
        wait_until_ready(process, log, workload)
        time.sleep(args.warmup)
        result.update(measure(probe, process.pid, args.seconds))
        if process.poll() is not None:
            raise RuntimeError(f"Ooblo exited during sampling: {log.read_text(errors='replace')}")
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
    return result


def command_output(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def metadata(warmup, seconds):
    return {
        "schema_version": 1,
        "started_at_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "hardware": {
            "model": command_output("sysctl", "-n", "hw.model"),
            "cpu": command_output("sysctl", "-n", "machdep.cpu.brand_string"),
            "arch": platform.machine(),
            "memory_bytes": int(command_output("sysctl", "-n", "hw.memsize")),
        },
        "macos": {"version": command_output("sw_vers", "-productVersion"),
                  "build": command_output("sw_vers", "-buildVersion")},
        "build": {
            "configuration": "Release",
            "compilation_condition": "OOBLO_BENCHMARK",
            "xcode": command_output("xcodebuild", "-version").splitlines(),
            "version": command_output("plutil", "-extract", "CFBundleShortVersionString", "raw",
                                      str(APP.parent.parent / "Info.plist")),
            "build_number": command_output("plutil", "-extract", "CFBundleVersion", "raw",
                                           str(APP.parent.parent / "Info.plist")),
            "git_head": command_output("git", "rev-parse", "HEAD"),
            "git_dirty": bool(command_output("git", "--no-optional-locks", "status", "--porcelain")),
            "executable_sha256": hashlib.sha256(APP.read_bytes()).hexdigest(),
        },
        "sampling": {
            "method": "proc_pid_rusage(RUSAGE_INFO_V0), external per-PID snapshots, CPU ticks scaled with mach_timebase_info",
            "warmup_seconds": warmup,
            "requested_sample_seconds": seconds,
            "interval_seconds": 1,
            "features": ["AppKit event loop", "in-memory JSON snapshot in fixture workloads"],
        },
    }


def run_inbox(directory, probe, report, args):
    report["schema_version"] = 3
    report["sampling"]["features"] = [
        "persistent menu bar observer, asynchronous first snapshot and unread-only SwiftUI panel",
        "account coordinator and in-memory provider fixtures with 60-second polling",
        "real panel creation and release; no GitHub requests, Keychain access, or system notifications",
    ]
    if args.authors:
        report["sampling"]["features"].append("synthetic author batches with 150 ms response latency")
    report["workloads"] = []
    args.output.parent.mkdir(parents=True, exist_ok=True)
    scenarios = (LARGE_SCENARIO,) if args.scenario == LARGE_SCENARIO[0] else SCENARIOS
    for scenario in scenarios:
        if args.scenario and scenario[0] != args.scenario:
            continue
        report["workloads"].append(run_scenario(APP, probe, Sample, measure, summarize, fixture, directory, scenario, args))
        args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Results: {args.output}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--warmup", type=int, default=10, help="warmup seconds per workload")
    parser.add_argument("--seconds", type=int, default=60, help="sample seconds per workload")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--menu-bar", action="store_true", help="enable the idle menu bar item")
    mode.add_argument("--inbox", action="store_true", help="measure the integrated inbox with synthetic accounts")
    parser.add_argument("--scenario", choices=[item[0] for item in (*SCENARIOS, LARGE_SCENARIO)],
                        help="measure just one integrated inbox scenario")
    parser.add_argument("--cycles", type=int, default=100, help="inbox open/close cycles, in batches of 10")
    parser.add_argument("--authors", action="store_true", help="enable synthetic author lookups in the inbox")
    parser.add_argument("--output", type=Path, default=BUILD / "result.json", help="summary JSON path")
    args = parser.parse_args()
    if args.warmup < 0 or args.seconds < 1:
        parser.error("--warmup must be nonnegative and --seconds must be positive")
    if (args.scenario or args.authors) and not args.inbox:
        parser.error("--scenario and --authors require --inbox")
    if args.inbox and (args.cycles < 10 or args.cycles % 10):
        parser.error("--cycles must be a positive multiple of 10")

    BUILD.mkdir(parents=True, exist_ok=True)
    build()
    with tempfile.TemporaryDirectory(dir=BUILD) as temporary_path:
        directory = Path(temporary_path)
        probe = load_probe(directory)
        report = metadata(args.warmup, args.seconds)
        if args.menu_bar:
            report["sampling"]["features"].append("menu bar item, popover disabled")
        if args.inbox:
            run_inbox(directory, probe, report, args)
            return
        report["workloads"] = [
            run_workload(probe, directory, count, args)
            for count in (None, 0, 100, 1000)
        ]

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Results: {args.output}")
    print("Workload   Footprint (MiB)  CPU (% of one core)  Interrupt / package wakeups  Seconds")
    for row in report["workloads"]:
        print(f"{row['workload']:>8} {row['mean_footprint_bytes'] / 2**20:17.3f}"
              f" {row['single_core_cpu_percent']:20.6f}"
              f" {row['interrupt_wakeups']:15} / {row['package_idle_wakeups']:<14}"
              f" {row['sample_seconds']:7.3f}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error))
