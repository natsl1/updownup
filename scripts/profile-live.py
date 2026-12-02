#!/usr/bin/env python3
"""Sample a running macOS app and its bundled sensor helper for one hour."""
import argparse
import csv
import ctypes as C
import json
import math
import os
from pathlib import Path
import plistlib
import statistics
import subprocess
import time
from datetime import datetime


class Usage(C.Structure):
    # Darwin's rusage_info_v0, from sys/resource.h.
    _fields_ = [("uuid", C.c_uint8 * 16)] + [
        (name, C.c_uint64) for name in
        ("user", "system", "pkg_wakes", "irq_wakes", "pageins", "wired",
         "resident", "footprint", "started", "exited")
    ]


class Timebase(C.Structure):
    _fields_ = [("numer", C.c_uint32), ("denom", C.c_uint32)]


lib = C.CDLL("/usr/lib/libSystem.B.dylib", use_errno=True)
lib.proc_pid_rusage.argtypes = [C.c_int, C.c_int, C.POINTER(Usage)]
lib.mach_continuous_time.restype = C.c_uint64
base = Timebase()
lib.mach_timebase_info(C.byref(base))
seconds_per_tick = base.numer / base.denom / 1e9
roles = ("app", "sensor", "total")
metrics = ("cpu_pct", "footprint_mib", "rss_mib")


def clock():
    return lib.mach_continuous_time() * seconds_per_tick


def timestamp():
    return datetime.now().astimezone().isoformat(timespec="seconds")


def snapshot(bundle):
    executables = bundle / "Contents/MacOS"
    targets = {str(executables / "updownup"), str(executables / "desk-sensor")}
    table = subprocess.check_output(
        ["/bin/ps", "-Aww", "-o", "pid=,ppid=,comm="], text=True, errors="replace", timeout=4)
    candidates = []
    for line in table.splitlines():
        fields = line.split(None, 2)
        if len(fields) == 3 and fields[2] in targets:
            candidates.append((int(fields[0]), int(fields[1]), Path(fields[2]).name))
    apps = {pid for pid, _, name in candidates if name == "updownup"}
    result = {"app": {}, "sensor": {}}
    for pid, parent, name in candidates:
        if name == "desk-sensor" and parent not in apps:
            continue
        u = Usage()
        if lib.proc_pid_rusage(pid, 0, C.byref(u)) != 0:
            raise OSError(C.get_errno(), "Could not sample " + name)
        bucket = result["app" if name == "updownup" else "sensor"]
        bucket[(pid, u.started)] = ((u.user + u.system) * seconds_per_tick,
                                    u.footprint / 2**20, u.resident / 2**20)
    result["total"] = {**result["app"], **result["sensor"]}
    return result


def distribution(values):
    if not values:
        return {}
    ordered = sorted(values)
    return {key: round(value, 3) for key, value in {
        "mean": statistics.mean(values), "p95": ordered[math.ceil(len(values) * .95) - 1],
        "peak": ordered[-1], "first": values[0], "last": values[-1]}.items()}


def summarize(rows):
    result = {}
    for role in roles:
        data = {}
        for metric in metrics:
            col = role + "_" + metric
            usable = [r for r in rows if r[col] is not None]
            stats = distribution([r[col] for r in usable])
            if metric == "cpu_pct" and usable:
                coverage = sum(r["interval_s"] for r in usable)
                stats["mean"] = round(sum(r[col] * r["interval_s"] for r in usable) / coverage, 3)
                stats["coverage_s"] = round(coverage, 2)
            data[metric] = stats
        result[role] = data
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, default=Path.home() / "Applications/updownup.app")
    parser.add_argument("--seconds", type=int, default=3600)
    parser.add_argument("--interval", type=int, default=5)
    parser.add_argument("--output", required=True, type=Path, help="New output directory")
    args = parser.parse_args()
    if not 1 <= args.interval <= args.seconds:
        parser.error("interval must be between 1 and seconds")
    app = args.app.expanduser().resolve()
    with (app / "Contents/Info.plist").open("rb") as f:
        version = plistlib.load(f)["CFBundleShortVersionString"]
    out = args.output.expanduser()
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    rows, previous = [], None
    start = clock()
    last = start
    start_text = timestamp()
    columns = ["timestamp", "elapsed_s", "interval_s", "app_pids", "sensor_pids", "status"]
    columns += [role + "_" + metric for role in roles for metric in metrics]
    with (out / "samples.csv").open("x", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=columns)
        writer.writeheader()
        while True:
            now = clock()
            elapsed, dt = now - start, now - last
            row = dict.fromkeys(columns)
            row.update(timestamp=timestamp(), elapsed_s=round(elapsed, 3), interval_s=round(dt, 4))
            if elapsed <= args.seconds + 1:
                try:
                    current = snapshot(app)
                    row["status"] = "ok" if current["app"] else "app_absent"
                    for role in ("app", "sensor"):
                        row[role + "_pids"] = " ".join(str(pid) for pid, _ in current[role])
                    for role in roles:
                        group = current[role]
                        if not group:
                            continue
                        row[role + "_footprint_mib"] = round(sum(v[1] for v in group.values()), 3)
                        row[role + "_rss_mib"] = round(sum(v[2] for v in group.values()), 3)
                        if previous and 0 < dt <= args.interval * 1.5 and group.keys() == previous[role].keys():
                            cpu = sum(v[0] - previous[role][k][0] for k, v in group.items())
                            row[role + "_cpu_pct"] = round(100 * cpu / dt, 4)
                    previous = current
                except (OSError, subprocess.SubprocessError) as exc:
                    row["status"] = str(exc)
                    previous = None
                writer.writerow(row)
                stream.flush()
                rows.append(row)
            done = elapsed >= args.seconds
            report = dict(version=version, started_at=start_text, updated_at=timestamp(),
                          status="finished" if done else "collecting", duration_s=args.seconds,
                          interval_s=args.interval, samples=len(rows),
                          app_present_samples=sum(bool(r["app_pids"]) for r in rows),
                          sensor_present_samples=sum(bool(r["sensor_pids"]) for r in rows),
                          error_samples=sum(r["status"] not in ("ok", "app_absent") for r in rows),
                          metrics=summarize(rows))
            tmp = out / "summary.tmp"
            tmp.write_text(json.dumps(report, indent=2) + "\n")
            os.replace(tmp, out / "summary.json")
            if done:
                break
            last = now
            next_slot = (math.floor((clock() - start) / args.interval) + 1) * args.interval
            time.sleep(max(0, start + min(next_slot, args.seconds) - clock()))


if __name__ == "__main__":
    main()
