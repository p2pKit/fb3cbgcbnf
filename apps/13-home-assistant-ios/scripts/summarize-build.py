#!/usr/bin/env python3
"""Classify an xcodebuild log from the Linux Swift Build front end.

Reads one or more logs (or a whole evidence directory) and prints a compact
summary: the first error, counts by phase, and named fingerprints for the
failure modes this qualification cares about (missing module, unsupported
build-system feature, macOS-only tooling, signing). It never edits the logs.

Usage:
    summarize-build.py LOG [LOG ...]
    summarize-build.py --dir EVIDENCE_DIR
"""

import argparse
import json
import re
from pathlib import Path

FINGERPRINTS = {
    "missing_module": re.compile(r"(no such module|module '([^']+)' not found|cannot find module)", re.I),
    "missing_framework": re.compile(r"(framework not found|library not found for -l)", re.I),
    "unsupported_build_feature": re.compile(r"(unsupported|not supported|unimplemented|unknown build setting|invalid build setting)", re.I),
    "macos_only_tool": re.compile(r"(PlistBuddy|swiftlint-0\.54\.0-macos|/usr/libexec)", re.I),
    "signing": re.compile(r"(code ?sign|provisioning profile|no signing certificate|requires a development team)", re.I),
    "swift_compiler_error": re.compile(r"(error: .*\.swift:\d+|SwiftCompile.*failed)", re.I),
    "linker_error": re.compile(r"(Undefined symbols|ld: |linker command failed)", re.I),
    "package_resolution": re.compile(r"(resolving package|failed to resolve|Dependencies could not be resolved|artifactbundle)", re.I),
    "timeout": re.compile(r"(timed out|timeout)", re.I),
    "interface_builder": re.compile(r"(ibtool|storyboard|nib)", re.I),
}

ERROR_LINE = re.compile(r"(^|\s)(error:|fatal error:|\[error\])", re.I)
WARNING_LINE = re.compile(r"(^|\s)(warning:|\[warning\])", re.I)


def summarize(path):
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError as error:
        return {"log": str(path), "read_error": str(error)}

    errors = [line.strip() for line in text.splitlines() if ERROR_LINE.search(line)]
    warnings = [line.strip() for line in text.splitlines() if WARNING_LINE.search(line)]
    counts = {}
    for name, pattern in FINGERPRINTS.items():
        hits = [line.strip() for line in text.splitlines() if pattern.search(line)]
        if hits:
            counts[name] = {"count": len(hits), "first": hits[0][:400]}

    tail = [line for line in text.splitlines() if line.strip()][-12:]
    return {
        "log": str(path),
        "lines": len(text.splitlines()),
        "error_count": len(errors),
        "warning_count": len(warnings),
        "first_error": errors[0][:600] if errors else None,
        "fingerprints": counts,
        "tail": tail,
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("logs", nargs="*", type=Path)
    parser.add_argument("--dir", type=Path)
    parser.add_argument("--json", type=Path)
    args = parser.parse_args()

    paths = list(args.logs)
    if args.dir:
        paths += sorted(args.dir.rglob("*.log"))

    summaries = [summarize(path) for path in paths]
    for item in summaries:
        print(f"\n## {item['log']}")
        if item.get("read_error"):
            print(f"  read error: {item['read_error']}")
            continue
        print(f"  lines={item['lines']} errors={item['error_count']} warnings={item['warning_count']}")
        if item["first_error"]:
            print(f"  first error: {item['first_error']}")
        for name, hit in item["fingerprints"].items():
            print(f"  {name}: {hit['count']}  ·  {hit['first']}")
        if item["tail"]:
            print("  tail:")
            for line in item["tail"]:
                print(f"    {line[:200]}")

    if args.json:
        args.json.write_text(json.dumps(summaries, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
