#!/usr/bin/env python3
"""Minimal, dependency-free verifier for a Kira Manga simulator .app handoff.

Checks what can be checked without Xcode: bundle identity, executable Mach-O identity
(arm64 / MH_EXECUTE / LC_BUILD_VERSION platform 7 = iOS Simulator), linkage mode of the
Kotlin framework, and a SHA-256 receipt. Everything else (min OS, entitlements) is left to
x86sim's own install validation, which is the authority.

Usage: verify_app.py <bundle.app> <expected-bundle-id> <expected-executable> <out-receipt.json>
"""

from __future__ import annotations

import hashlib
import json
import plistlib
import struct
import sys
from pathlib import Path

MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
MH_EXECUTE = 2
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
PLATFORM_IOSSIMULATOR = 7
PLATFORM_IOS = 2


def fail(message: str) -> "None":
    print(f"::error::{message}", file=sys.stderr)
    raise SystemExit(1)


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def macho_facts(path: Path) -> dict:
    data = path.read_bytes()
    if len(data) < 32:
        fail(f"{path.name} is too small to be a Mach-O executable")
    (magic, cputype, cpusubtype, filetype, ncmds, _sizeofcmds, _flags, _reserved) = struct.unpack_from(
        "<IiiIIIII", data, 0)
    if magic != MH_MAGIC_64:
        fail(f"{path.name} is not a 64-bit Mach-O (magic 0x{magic:08x})")
    if cputype & 0xFFFFFFFF != CPU_TYPE_ARM64:
        fail(f"{path.name} is not arm64 (cputype 0x{cputype:08x})")
    if filetype != MH_EXECUTE:
        fail(f"{path.name} is not MH_EXECUTE (filetype {filetype})")
    offset = 32
    platform = None
    minos = None
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, offset)
        if cmdsize < 8:
            fail("malformed load command")
        if cmd == LC_BUILD_VERSION:
            platform, minos = struct.unpack_from("<II", data, offset + 8)
        elif cmd == LC_VERSION_MIN_IPHONEOS and platform is None:
            (version,) = struct.unpack_from("<I", data, offset + 8)
            platform, minos = (PLATFORM_IOS, version)
        offset += cmdsize
    if platform != PLATFORM_IOSSIMULATOR:
        fail(f"{path.name} build platform is {platform!r}, expected {PLATFORM_IOSSIMULATOR} (iOS Simulator)")
    return {
        "cputype": "arm64",
        "filetype": "MH_EXECUTE",
        "platform": platform,
        "minos_raw": minos,
        "minimum_os": f"{(minos >> 16) & 0xFFFF}.{(minos >> 8) & 0xFF}.{minos & 0xFF}" if minos else None,
        "bytes": len(data),
    }


def main() -> int:
    if len(sys.argv) != 5:
        print(__doc__, file=sys.stderr)
        return 2
    bundle, expected_id, expected_exec, out = sys.argv[1:5]
    bundle = Path(bundle)
    if not bundle.is_dir() or bundle.is_symlink():
        fail(f"missing or symlinked app bundle: {bundle}")
    info_path = bundle / "Info.plist"
    if not info_path.is_file():
        fail("app bundle has no Info.plist")
    with info_path.open("rb") as handle:
        info = plistlib.load(handle)
    if info.get("CFBundleIdentifier") != expected_id:
        fail(f"CFBundleIdentifier is {info.get('CFBundleIdentifier')!r}, expected {expected_id!r}")
    if info.get("CFBundleExecutable") != expected_exec:
        fail(f"CFBundleExecutable is {info.get('CFBundleExecutable')!r}, expected {expected_exec!r}")
    executable = bundle / expected_exec
    if not executable.is_file():
        fail(f"missing executable {expected_exec}")
    facts = macho_facts(executable)

    frameworks_dir = bundle / "Frameworks"
    embedded = sorted(p.name for p in frameworks_dir.iterdir()) if frameworks_dir.is_dir() else []
    if any(name.startswith("ComposeApp") for name in embedded):
        fail("ComposeApp is embedded as a dynamic framework; the app declares a static framework")

    receipt = {
        "schemaVersion": 1,
        "app": "kira-manga",
        "bundle_id": expected_id,
        "product": bundle.name,
        "executable": facts,
        "info_plist_sha256": sha256(info_path),
        "executable_sha256": sha256(executable),
        "embedded_frameworks": embedded,
        "framework_linkage": "static",
        "bundle_file_count": sum(1 for p in bundle.rglob("*") if p.is_file()),
    }
    Path(out).write_text(json.dumps(receipt, indent=2, sort_keys=True) + "\n")
    print(json.dumps({k: receipt[k] for k in ("bundle_id", "product", "executable",
                                             "bundle_file_count")}, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
