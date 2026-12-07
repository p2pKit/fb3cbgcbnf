#!/usr/bin/env python3
"""Aggregate the PeopleInSpace qualification artifacts into one sanitized summary.

    python3 summarize.py <downloaded-artifacts-dir> <output.json>

Only receipts and summaries are read; no SDK bytes, tokens or private paths are copied.
"""

import json
import os
import sys
from pathlib import Path

ARTIFACTS = {
    "gate": "pis07-build/**/gate.json",
    "secret": "pis07-preflight/**/secret-probe.json",
    "probe": "pis07-linux-gradle/**/apple-target-probe.txt",
    "jvm": "pis07-linux-gradle/**/jvm-test-result.txt",
    "functional": "pis07-runtime/**/functional.json",
    "swift_export": "pis07-build/**/swift-export/receipt.json",
}


def first(root, pattern):
    return next(iter(sorted(root.glob(pattern))), None)


def read_json(path):
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return None


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    artifacts, target = Path(argv[1]), Path(argv[2])

    summary = {
        "app": "PeopleInSpace",
        "app_repository": os.environ.get("APP_REPOSITORY"),
        "app_commit": os.environ.get("APP_COMMIT"),
        "jobs": {
            "preflight": os.environ.get("PREFLIGHT_OUTCOME"),
            "linux_gradle": os.environ.get("LINUX_GRADLE_OUTCOME"),
            "build_option_a": os.environ.get("BUILD_OUTCOME"),
            "runtime_sim": os.environ.get("RUNTIME_OUTCOME"),
            "performance": os.environ.get("PERF_OUTCOME"),
        },
        "build": {},
        "runtime": {},
        "performance": {},
    }

    if (path := first(artifacts, ARTIFACTS["gate"])):
        summary["build"] = read_json(path) or {}
    if (path := first(artifacts, ARTIFACTS["secret"])):
        summary["secrets"] = read_json(path) or {}
    if (path := first(artifacts, ARTIFACTS["probe"])):
        summary["linux_gradle_probe"] = path.read_text().splitlines()[:16]
    if (path := first(artifacts, ARTIFACTS["jvm"])):
        summary["shared_jvm_tests"] = path.read_text().splitlines()[:40]
    if (path := first(artifacts, ARTIFACTS["swift_export"])):
        receipt = read_json(path) or {}
        summary["swift_export"] = {key: receipt.get(key) for key in
                                   ("configuration", "file_count", "total_bytes", "archives")}
    if (path := first(artifacts, ARTIFACTS["functional"])):
        summary["runtime"] = (read_json(path) or {}).get("summary", {})
        summary["runtime_journeys"] = [
            {"journey": entry.get("journey"), "status": entry.get("status")}
            for entry in (read_json(path) or {}).get("journeys", [])
        ]
    for path in sorted(artifacts.glob("pis07-performance-*/*.json")):
        summary["performance"][path.stem] = (read_json(path) or {}).get("summary", {})

    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(summary, indent=2) + "\n")
    print(json.dumps(summary["jobs"], indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
