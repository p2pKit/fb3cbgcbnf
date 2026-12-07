#!/usr/bin/env python3
"""Launch / interaction / memory measurements for the WireGuard iOS app on x86sim.

Deliberately conservative: every number is measured with the pinned CLI, reported as a list of
samples plus min/median/max, and nothing is compared to an "expected" threshold that the platform
baseline does not define. The 1x and 2x fidelity runs are stored separately by the caller so the
two can be compared side by side.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import statistics
import subprocess
import sys
import time

BOOT_LABEL = "WireGuard"


def x86sim(phone: str, *args: str, timeout: int = 120) -> subprocess.CompletedProcess:
    return subprocess.run(["x86sim", "--phone", phone, *args], capture_output=True, text=True, timeout=timeout)


def snapshot_text(phone: str) -> str:
    proc = x86sim(phone, "snapshot")
    return proc.stdout or ""


def app_memory(phone: str, bundle: str) -> dict:
    proc = x86sim(phone, "app-state", bundle, "--json")
    try:
        return json.loads(proc.stdout)
    except Exception:
        text = (proc.stdout or "") + "\n" + (proc.stderr or "")
        rss = re.search(r"(?i)memory[^\d]*([\d.]+)\s*(mb|mib|kb)", text)
        return {"memory_text": text[-400:], "memory_match": rss.group(0) if rss else None}


def wait_for_label(phone: str, needle: str, timeout: float) -> float | None:
    start = time.time()
    while time.time() - start < timeout:
        if needle in snapshot_text(phone):
            return time.time() - start
        time.sleep(0.2)
    return None


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--phone", required=True)
    ap.add_argument("--bundle", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--fidelity", default="1x")
    ap.add_argument("--runs", type=int, default=3)
    args = ap.parse_args()

    samples = {"cold_launch_s": [], "warm_launch_s": [], "snapshot_ms": [], "tap_roundtrip_ms": [],
               "memory": [], "fidelity": args.fidelity}

    for i in range(args.runs):
        # cold: terminate first
        x86sim(args.phone, "terminate", args.bundle)
        time.sleep(1.0)
        t0 = time.time()
        x86sim(args.phone, "launch", args.bundle)
        seen = wait_for_label(args.phone, BOOT_LABEL, timeout=60)
        if seen is None:
            print(json.dumps({"error": "app did not reach the tunnel list", "run": i}), file=sys.stderr)
            return 1
        samples["cold_launch_s"].append(round(time.time() - t0, 3))
        samples["memory"].append(app_memory(args.phone, args.bundle))

        # warm: background then foreground
        x86sim(args.phone, "home")
        time.sleep(0.8)
        t0 = time.time()
        x86sim(args.phone, "launch", args.bundle)
        if wait_for_label(args.phone, BOOT_LABEL, timeout=30) is not None:
            samples["warm_launch_s"].append(round(time.time() - t0, 3))

        # snapshot cost
        for _ in range(5):
            t0 = time.time()
            snapshot_text(args.phone)
            samples["snapshot_ms"].append(round((time.time() - t0) * 1000, 1))

        # tap round-trip (home screen press + snapshot settle is included by the CLI itself)
        for _ in range(3):
            t0 = time.time()
            x86sim(args.phone, "tap", "WireGuard")
            x86sim(args.phone, "snapshot")
            samples["tap_roundtrip_ms"].append(round((time.time() - t0) * 1000, 1))

    summary = dict(samples)
    for key in ("cold_launch_s", "warm_launch_s", "snapshot_ms", "tap_roundtrip_ms"):
        vals = [v for v in samples[key] if isinstance(v, (int, float))]
        if vals:
            summary[f"{key}_min"] = min(vals)
            summary[f"{key}_median"] = round(statistics.median(vals), 3)
            summary[f"{key}_max"] = max(vals)
    os.makedirs(args.out, exist_ok=True)
    path = os.path.join(args.out, f"perf-{args.fidelity}.json")
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(summary, fh, indent=2)
    print(json.dumps({k: summary[k] for k in summary if k.endswith(("_min", "_median", "_max"))}, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
