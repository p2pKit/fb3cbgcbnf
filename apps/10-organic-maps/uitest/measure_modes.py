#!/usr/bin/env python3
"""Collect 1x/2x launch, memory and stability evidence for Organic Maps.

Reads only files that the runtime job already produced (screenshots, app-state,
logs, listapps).  It never invents frame rates: if the data needed for a metric
is absent it reports ``insufficient-evidence`` for that metric.

Usage: python3 measure_modes.py --evidence evidence/runtime --modes 1x 2x
"""
from __future__ import annotations

import argparse
import json
import re
from pathlib import Path


def parse_app_state(path: Path) -> dict:
    if not path.exists():
        return {}
    text = path.read_text(encoding="utf-8", errors="replace")
    values = {}
    for key in ("memory", "resident", "state", "pid", "exit"):
        match = re.search(rf"{key}[^0-9]*([0-9]+(?:\.[0-9]+)?)\s*([KMG]i?B)?", text, re.I)
        if match:
            values[key] = match.group(0).strip()
    return values


def parse_log(path: Path) -> dict:
    if not path.exists():
        return {}
    text = path.read_text(encoding="utf-8", errors="replace")
    return {
        "lines": len(text.splitlines()),
        "errors": len(re.findall(r"\b(error|fatal|crash|exception)\b", text, re.I)),
        "metal_unimplemented": len(re.findall(r"unimplemented", text, re.I)),
        "metallib_missing": len(re.findall(r"metallib|newLibraryWithFile", text, re.I)),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--modes", nargs="+", default=["1x", "2x"])
    args = parser.parse_args()

    result = {"schema": 1, "modes": {}}
    for mode in args.modes:
        shot = args.evidence / f"{mode}-launch.png"
        state = parse_app_state(args.evidence / f"{mode}-app-state.txt")
        log = parse_log(args.evidence / f"{mode}-first-launch.log")
        entry = {
            "screenshot": str(shot) if shot.exists() else None,
            "screenshot_bytes": shot.stat().st_size if shot.exists() else None,
            "app_state": state,
            "log": log,
        }
        entry["status"] = (
            "observed" if shot.exists() and state else "insufficient-evidence"
        )
        result["modes"][mode] = entry

    (args.evidence / "metrics.json").write_text(json.dumps(result, indent=1) + "\n", encoding="utf-8")
    for mode, entry in result["modes"].items():
        print(f"{mode}: {entry['status']} screenshot={entry['screenshot_bytes']} state={entry['app_state']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
