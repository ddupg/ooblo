"""Compare webhook loads using fresh Release inbox processes and a loopback server."""

import argparse
import http.server
import json
import os
from pathlib import Path
import subprocess
import tempfile
import threading
import time

import run
from inbox_benchmark import counters, request, wait_for_reply


class Receiver(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        self.rfile.read(int(self.headers["Content-Length"]))
        self.server.requests += 1
        self.send_response(503 if self.path == "/retry" else 202)
        self.end_headers()

    def log_message(self, *args):
        pass


def scenario(directory, probe, server, mode, seconds, background):
    fixture = directory / "inbox.json"
    fixture.write_bytes(run.fixture(100))
    log = directory / f"{mode}.log"
    server.requests = 0
    env = dict(os.environ, OOBLO_BENCHMARK_PORT=str(server.server_port))
    with log.open("wb") as output:
        process = subprocess.Popen([str(run.APP), "--benchmark-inbox", str(fixture)],
                                   stdin=subprocess.PIPE, stdout=output, stderr=subprocess.STDOUT, env=env)
    try:
        wait_for_reply(process, log, "ooblo-benchmark-ready 100")
        if mode == "idle":
            request(process, log, mode)
        time.sleep(3)
        idle = run.measure(probe, process.pid, seconds)
        polls = int(request(process, log, "polls"))
        start = time.monotonic_ns()
        samples = [(start, counters(probe, process.pid, run.Sample))]
        if mode in ("burst", "retry"):
            request(process, log, mode)
        if background:
            marked, duration = request(process, log, "mark").split()
            action = {"marked": int(marked), "mark_ms": round(float(duration) * 1000, 2)}
        else:
            action = {"open_ms": round(float(request(process, log, "open")) * 1000, 2)}
            request(process, log, "close")
        for index in range(1, seconds + 1):
            time.sleep(max(0, index - (time.monotonic_ns() - start) / 1e9))
            samples.append((time.monotonic_ns(), counters(probe, process.pid, run.Sample)))
        result = run.summarize(samples)
        result.update(idle=idle, mode=mode, **action,
                      polls=int(request(process, log, "polls")) - polls,
                      deliveries=int(request(process, log, "delivery")), requests=server.requests)
        expected = {"burst": (32, 32), "retry": (1, 3)}.get(mode, (0, 0))
        if (result["deliveries"], server.requests) != expected:
            raise RuntimeError(result)
        print(mode, action, result["requests"], flush=True)
        return result
    finally:
        process.stdin.close()
        process.terminate()
        process.wait(timeout=10)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--background", action="store_true", help="measure local bulk mark-read instead of opening a window")
    args = parser.parse_args()
    run.BUILD.mkdir(parents=True, exist_ok=True)
    run.build()
    with tempfile.TemporaryDirectory(dir=run.BUILD) as temporary, \
            http.server.HTTPServer(("127.0.0.1", 0), Receiver) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        directory = Path(temporary)
        probe = run.load_probe(directory)
        results = [scenario(directory, probe, server, mode, 10, args.background) for mode in ("off", "idle", "burst", "retry")]
        server.shutdown()
        filename = "webhooks-background.json" if args.background else "webhooks.json"
        (run.BUILD / filename).write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()
