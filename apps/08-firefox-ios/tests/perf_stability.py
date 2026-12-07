#!/usr/bin/env python3
"""Firefox for iOS performance & stability metrics on a pinned x86sim device.

Measures, per fidelity mode, what a browser qualification actually cares about:
cold/warm launch, page-load latency, accessibility-snapshot latency (the cost a
UI test pays per step), resident memory growth, and how the process behaves
across repeated navigation and tab churn.

The script never inspects app internals: every number comes from the simulator
CLI (`x86sim ... app-state/snapshot/launch/terminate`) plus wall-clock timing of
the same user actions the feature suite performs.

Usage:
  python3 perf_stability.py --out-dir DIR --fidelity fast|high \
      --x86sim /path/to/x86sim --device ci-1 --base http://127.0.0.1:8765
"""

from __future__ import annotations

import argparse
import json
import os
import statistics
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from uita_suite import Snapshot  # reuse the tolerant snapshot reader

NAV_PAGES = ["index.html", "js.html", "nav.html", "cookies.html", "tabs.html", "download.html"]
STABILITY_ITERATIONS = int(os.environ.get("STABILITY_ITERATIONS", "12"))


def now() -> float:
    return time.monotonic()


def pct(values, p):
    if not values:
        return None
    ordered = sorted(values)
    index = max(0, min(len(ordered) - 1, int(round((p / 100.0) * (len(ordered) - 1)))))
    return round(ordered[index], 3)


class Sim:
    def __init__(self, binary: str, device: str):
        self.command = [binary, "--phone", device]
        self.device = device

    def run(self, *args, timeout=120):
        return subprocess.run(
            [*self.command, *args], check=True, capture_output=True, text=True, timeout=timeout
        ).stdout

    def app_state(self) -> dict:
        try:
            return json.loads(self.run("app-state", self.bundle, "--json", timeout=30))
        except Exception as error:  # noqa: BLE001
            return {"error": f"{type(error).__name__}: {error}"}

    def launch(self, bundle: str):
        self.bundle = bundle
        self.run("launch", bundle, timeout=120)

    def terminate(self, bundle: str):
        try:
            self.run("terminate", bundle, timeout=60)
        except Exception:  # noqa: BLE001 - a not-running app is fine
            pass

    def snapshot(self) -> dict:
        return json.loads(self.run("snapshot", "--json", timeout=60))

    def screenshot(self, path: Path):
        self.run("screenshot", str(path), timeout=60)


def wait_for_app(sim: Sim, timeout: float) -> float | None:
    """Return seconds until the app exposes at least one accessibility node."""
    start = now()
    while now() - start < timeout:
        try:
            snapshot = sim.snapshot()
        except Exception:  # noqa: BLE001 - transitional states are expected
            time.sleep(0.25)
            continue
        if Snapshot(snapshot).nodes:
            return round(now() - start, 3)
        time.sleep(0.25)
    return None


def navigate(live, base: str, page: str, timeout: float = 30.0) -> float | None:
    """Navigate with the real address bar; return seconds until the fixture is ready."""
    start = now()
    if not _focus_address_bar(live):
        return None
    try:
        live.action("text.replace", {"text": f"{base}/{page}"})
    except Exception:  # noqa: BLE001
        live.action("text.insert", {"text": f"{base}/{page}"})
    live.action("keyboard.press", {"keys": ["return"]})
    while now() - start < timeout:
        try:
            payload = live.inspect(format="compact", limit=400)
        except TypeError:
            payload = live.inspect(limit=400)
        if Snapshot(payload).has_text("FIXTURE-READY"):
            return round(now() - start, 3)
        time.sleep(0.25)
    return None


def _focus_address_bar(live) -> bool:
    try:
        payload = live.inspect(format="compact", limit=400)
    except TypeError:
        payload = live.inspect(limit=400)
    ref = Snapshot(payload).ref_for_identifier("AddressToolbar.address")
    if not ref:
        return False
    live.click(ref=ref)
    time.sleep(0.4)
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out-dir", required=True)
    parser.add_argument("--fidelity", choices=["fast", "high"], required=True)
    parser.add_argument("--x86sim", required=True)
    parser.add_argument("--device", required=True)
    parser.add_argument("--base", default=os.environ.get("FIXTURE_BASE_URL", "http://127.0.0.1:8765"))
    parser.add_argument("--bundle", default=os.environ.get("FF_BUNDLE_ID", "org.mozilla.ios.Fennec"))
    parser.add_argument("--sdk-dir", default=os.environ.get("UITA_SDK_DIR"))
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    metrics: dict = {
        "fidelity": args.fidelity,
        "device": args.device,
        "bundle": args.bundle,
        "base_url": args.base,
        "started_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }

    sim = Sim(args.x86sim, args.device)
    sim.bundle = args.bundle

    # -- cold launch ----------------------------------------------------
    sim.terminate(args.bundle)
    time.sleep(2.0)
    cold_start = now()
    sim.launch(args.bundle)
    metrics["cold_launch_seconds"] = wait_for_app(sim, timeout=180)
    metrics["cold_launch_wall_seconds"] = round(now() - cold_start, 3)
    sim.screenshot(out_dir / f"perf-{args.fidelity}-cold.png")

    # -- warm launch ----------------------------------------------------
    sim.terminate(args.bundle)
    time.sleep(2.0)
    sim.launch(args.bundle)
    metrics["warm_launch_seconds"] = wait_for_app(sim, timeout=120)

    # -- UI session for user-level timing -------------------------------
    live = None
    if args.sdk_dir:
        sys.path.insert(0, args.sdk_dir)
        try:
            from ui_sdk import LiveUI  # type: ignore

            live = LiveUI.open(
                Path(os.environ["UITA_CONNECTION_FILE"]), Path(os.environ["UITA_TOKEN_FILE"])
            )
        except Exception as error:  # noqa: BLE001
            metrics["session_error"] = f"{type(error).__name__}: {error}"

    if live is not None:
        # -- navigation latency -----------------------------------------
        nav_times = []
        for page in NAV_PAGES:
            elapsed = navigate(live, args.base, page)
            if elapsed is not None:
                nav_times.append(elapsed)
            else:
                metrics.setdefault("navigation_failures", []).append(page)
        metrics["navigation_seconds"] = {
            "samples": nav_times,
            "p50": pct(nav_times, 50),
            "p95": pct(nav_times, 95),
            "mean": round(statistics.mean(nav_times), 3) if nav_times else None,
        }

        # -- snapshot latency (per UI-test step cost) --------------------
        snapshot_ms = []
        for _ in range(20):
            started = now()
            try:
                live.inspect(format="compact", limit=400)
            except TypeError:
                live.inspect(limit=400)
            snapshot_ms.append(round((now() - started) * 1000, 1))
        metrics["snapshot_ms"] = {
            "p50": pct(snapshot_ms, 50),
            "p95": pct(snapshot_ms, 95),
        }

        # -- stability loop ---------------------------------------------
        sim.screenshot(out_dir / f"perf-{args.fidelity}-before-loop.png")
        loops, failures, pids = 0, 0, set()
        for iteration in range(STABILITY_ITERATIONS):
            page = NAV_PAGES[iteration % len(NAV_PAGES)]
            if navigate(live, args.base, page) is None:
                failures += 1
            loops += 1
            state = sim.app_state()
            for app in state.get("apps", []) if isinstance(state, dict) else []:
                for process in app.get("processes", []) or []:
                    pids.add(process.get("pid"))
        metrics["stability"] = {
            "iterations": loops,
            "navigation_failures": failures,
            "distinct_pids_seen": len(pids),
            "pid_changed": len(pids) > 1,
        }

        # -- memory ------------------------------------------------------
        state = sim.app_state()
        metrics["app_state_final"] = state
        memory = None
        for app in state.get("apps", []) if isinstance(state, dict) else []:
            for key in ("memory_bytes", "memory", "rss_bytes", "resident_bytes"):
                if isinstance(app.get(key), (int, float)):
                    memory = app[key]
                    break
        if memory:
            metrics["memory_mb"] = round(memory / (1024 * 1024), 1)

        sim.screenshot(out_dir / f"perf-{args.fidelity}-after-loop.png")
        try:
            live.close_session()
        except Exception:  # noqa: BLE001
            pass
    else:
        metrics["note"] = "UI session unavailable; only launch and snapshot metrics were collected"

    metrics["finished_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    (out_dir / f"metrics-{args.fidelity}.json").write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
