#!/usr/bin/env python3
"""Run one command and record wall time, CPU time and peak RSS beside its log.

Used by apps/09-vlc-ios/run-qualification.sh so that every Phase B step carries honest
duration/CPU/memory numbers instead of an estimate.

Usage: measure-exec.py <log-path> <json-path> <workdir> -- <command...>
"""

from __future__ import annotations

import json
import os
import resource
import subprocess
import sys
import time


def main() -> int:
    if len(sys.argv) < 6 or sys.argv[4] != "--":
        print("usage: measure-exec.py LOG JSON WORKDIR -- CMD...", file=sys.stderr)
        return 2
    log_path, json_path, workdir = sys.argv[1:4]
    command = sys.argv[5:]

    started = time.time()
    before = resource.getrusage(resource.RUSAGE_CHILDREN)
    os.makedirs(os.path.dirname(log_path) or ".", exist_ok=True)
    with open(log_path, "ab") as log:
        log.write(("\n$ " + " ".join(command) + "\n").encode())
        log.flush()
        try:
            proc = subprocess.run(command, cwd=workdir, stdout=log, stderr=subprocess.STDOUT)
            rc = proc.returncode
        except FileNotFoundError as error:
            log.write(f"command not found: {error}\n".encode())
            rc = 127
        except PermissionError as error:
            log.write(f"permission denied: {error}\n".encode())
            rc = 126
    wall = time.time() - started
    after = resource.getrusage(resource.RUSAGE_CHILDREN)

    record = {
        "command": command,
        "workdir": workdir,
        "returncode": rc,
        "wall_seconds": round(wall, 2),
        "cpu_seconds": round(
            (after.ru_utime - before.ru_utime) + (after.ru_stime - before.ru_stime), 2
        ),
        "peak_rss_mb": round(after.ru_maxrss / 1024.0, 1),
        "log": os.path.relpath(log_path, os.path.dirname(json_path) or "."),
    }
    os.makedirs(os.path.dirname(json_path) or ".", exist_ok=True)
    with open(json_path, "w", encoding="utf-8") as handle:
        json.dump(record, handle, indent=2)
    print(json.dumps(record))
    return 0


if __name__ == "__main__":
    sys.exit(main())
