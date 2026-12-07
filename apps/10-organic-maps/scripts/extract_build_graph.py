#!/usr/bin/env python3
"""Read-only extraction of the Organic Maps Xcode build graph.

Parses every ``*.pbxproj`` in a checkout without modifying it and emits a
deterministic JSON summary: projects, native targets, product types, build
configurations, shell-script phases and source-file counts.  The output is the
evidence used by REPORT.md / BUILD-ANALYSIS.md to argue that the app is built
by Xcode (43 projects / 73 targets), not by SwiftPM or a single CMake project.

Usage: python3 extract_build_graph.py <repo-root> <output.json>
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import sys

TARGET_RE = re.compile(
    r"/\* (?P<comment>.*?) \*/ = \{\s*isa = PBXNativeTarget;(?P<body>.*?)\n\t\t\};",
    re.S,
)
NAME_RE = re.compile(r"\bname = (?:\"([^\"]+)\"|([A-Za-z0-9_.+\-]+));")
PRODUCT_RE = re.compile(r"productType = \"([^\"]+)\";")
SCRIPT_RE = re.compile(r"shellScript = \"(.*?)\";", re.S)


def first_name(body: str) -> str:
    m = NAME_RE.search(body)
    if not m:
        return "?"
    return m.group(1) or m.group(2)


def analyse(path: str) -> dict:
    with open(path, encoding="utf-8", errors="replace") as handle:
        text = handle.read()
    targets = []
    for match in TARGET_RE.finditer(text):
        body = match.group("body")
        targets.append(
            {
                "name": first_name(body),
                "product_type": (PRODUCT_RE.search(body) or [None, None])[1]
                if PRODUCT_RE.search(body)
                else None,
                "shell_script_phases": len(SCRIPT_RE.findall(body)),
            }
        )
    return {
        "path": path,
        "targets": targets,
        "source_build_files": len(re.findall(r"in Sources \*/", text)),
        "shell_scripts": [s[:400] for s in SCRIPT_RE.findall(text)],
        "configurations": sorted(set(re.findall(r"name = (Debug|Release);", text))),
    }


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root, output = sys.argv[1], sys.argv[2]
    projects = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in {".git", "build", "build-xcode"}]
        for name in filenames:
            if name == "project.pbxproj":
                full = os.path.join(dirpath, name)
                entry = analyse(full)
                entry["path"] = os.path.relpath(full, root)
                projects.append(entry)
    projects.sort(key=lambda p: p["path"])
    targets = [t for p in projects for t in p["targets"]]
    result = {
        "schema": 1,
        "project_count": len(projects),
        "native_target_count": len(targets),
        "product_types": sorted({t["product_type"] for t in targets if t["product_type"]}),
        "projects": projects,
        "digest": hashlib.sha256(
            json.dumps(projects, sort_keys=True).encode()
        ).hexdigest(),
    }
    with open(output, "w", encoding="utf-8") as handle:
        json.dump(result, handle, indent=1, sort_keys=True)
        handle.write("\n")
    print(
        f"projects={result['project_count']} targets={result['native_target_count']} "
        f"digest={result['digest']}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
