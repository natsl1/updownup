#!/usr/bin/env python3
"""Measure the bundled app and reader in an isolated session. Quit the normal app first."""
import argparse
import json
import pathlib
import re
import shutil
import statistics
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("app", nargs="?", type=pathlib.Path, default=pathlib.Path.home() / "Applications/updownup.app")
parser.add_argument("--profile", type=pathlib.Path, help="Copy a test hardware profile into the isolated session.")
parser.add_argument("--diagnostics", action="store_true", help="Measure with the live Diagnostics window visible.")
parser.add_argument("--position", choices=("Sitting", "Standing"), help="Start an active session in this position and verify that time accrued.")
args = parser.parse_args()

def cpu_seconds(clock):
    total = 0.0
    for field in clock.split(":"):
        total = 60 * total + float(field)
    return total

with tempfile.TemporaryDirectory() as state:
    directory = pathlib.Path(state)
    if args.position:
        (directory / "history.json").write_text(json.dumps({
            "lastPosition": args.position, "lastConfirmed": args.position, "intervals": [], "completions": []
        }))
        (directory / "settings.json").write_text(json.dumps({
            "sitMinutes": 30, "standMinutes": 5, "idleMinutes": 60, "pauseIdle": True,
            "notifications": False, "sensitivity": 1.0, "finishedSetup": True
        }))
    if args.profile:
        shutil.copyfile(args.profile, pathlib.Path(state) / "profile.json")
    command = [str(args.app.resolve() / "Contents/MacOS/updownup"), "--benchmark", "--data-dir", state]
    if args.diagnostics:
        command.append("--diagnostics")
    with subprocess.Popen(command, stdout=subprocess.PIPE, text=True) as proc:
        observations = []
        start = time.monotonic()
        try:
            while proc.poll() is None:
                if time.monotonic() - start > 50:
                    raise SystemExit("Benchmark did not finish within 50 seconds.")
                time.sleep(2)
                table = subprocess.check_output(["ps", "-axo", "pid=,ppid=,%cpu=,rss=,time="], text=True)
                rows = [line.split() for line in table.splitlines()]
                relevant = sorted((r for r in rows if len(r) == 5 and (int(r[0]) == proc.pid or int(r[1]) == proc.pid)),
                                  key=lambda r: int(r[0]) != proc.pid)
                if len(relevant) == 2:
                    observations.append((sum(float(r[2]) for r in relevant), sum(int(r[3]) for r in relevant)/1024,
                                         time.monotonic(), cpu_seconds(relevant[0][4]), cpu_seconds(relevant[1][4])))
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
        status = proc.stdout.read().strip()
    if proc.returncode or len(observations) < 15 or "online true" not in status:
        raise SystemExit("Live monitoring benchmark failed: " + status)
    if args.position:
        archive = json.loads((directory / "history.json").read_text())
        counted = sum(i["end"] - i["start"] for i in archive["intervals"] if i["position"] == args.position)
        if counted < 30 or archive["completions"] or archive["lastPosition"] != args.position:
            raise SystemExit("Expected 30 counted seconds in the selected position with no transitions.")
    rate = re.search(r"delivered ([\d.]+) Hz", status)
    if not rate or float(rate[1]) <= 0:
        raise SystemExit("No measured sensor rate: " + status)
    # ps %CPU is smoothed and includes launch. Cumulative CPU time over a
    # warmed interval gives an independent reading for each process.
    first, last = observations[1], observations[-1]
    elapsed = last[2] - first[2]
    app_cpu = 100 * (last[3] - first[3]) / elapsed
    reader_cpu = 100 * (last[4] - first[4]) / elapsed
    print(json.dumps({
        "mode": "live sensors, release, " + ("diagnostics visible" if args.diagnostics else "windows closed"),
        "test_profile_supplied": bool(args.profile),
        "position": args.position, "steady_seconds": elapsed, "steady_app_cpu_percent": app_cpu,
        "steady_reader_cpu_percent": reader_cpu, "steady_total_cpu_percent": app_cpu + reader_cpu,
        "duration_s": 35, "interval_s": 2, "observations": len(observations),
        "cpu_percent_mean": statistics.mean(v[0] for v in observations),
        "cpu_percent_max": max(v[0] for v in observations),
        "summed_rss_mib_mean": statistics.mean(v[1] for v in observations),
        "summed_rss_mib_max": max(v[1] for v in observations),
        "summed_rss_mib_first": observations[0][1], "summed_rss_mib_last": observations[-1][1],
        "status_at_end": status,
    }, indent=2))
