#!/usr/bin/env python3
"""Read-only metadata probe for the VLCKit binary SwiftPM artifact pinned by vlc-ios.

VLC-iOS does not vendor VLCKit; it consumes VLCKit 4.0.0-a27 from code.videolan.org as a
SwiftPM `binaryTarget`. The artifact is a ~1 GB zip, so this probe never downloads it:
it uses HTTP Range requests to read the ZIP central directory and the first bytes of the
simulator slice of `VLCKit.framework/VLCKit`, then reports:

  * the artifact size / SHA-less identity (URL taken from the pinned Package.swift),
  * the xcframework slices (platform, variant, architectures),
  * the Mach-O fat header of the iOS simulator slice,
  * the slice's LC_BUILD_VERSION (platform / minimum OS / SDK) and LC_LOAD_DYLIB list.

That load-command list is the primary evidence for which Apple subsystems VLC's playback
pipeline depends on at runtime (VideoToolbox, AudioToolbox/AVFAudio, CoreMedia, OpenGLES,
Metal, AVFoundation, CoreImage, ...), which is exactly what an emulated simulator must
implement for playback to work.

Usage: probe-vlckit.py [--output PATH] [--url URL]
Exit codes: 0 on success, 2 on a structural parse failure.
"""

from __future__ import annotations

import argparse
import io
import json
import plistlib
import struct
import sys
import urllib.request
import zlib

DEFAULT_URL = "https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20261203-1741.zip"

# LC_* constants we care about.
LC_LOAD_DYLIB = 0x0C
LC_ID_DYLIB = 0x0D
LC_LOAD_WEAK_DYLIB = 0x8000001F
LC_BUILD_VERSION = 0x32

PLATFORMS = {
    1: "macOS",
    2: "iOS",
    3: "tvOS",
    4: "watchOS",
    5: "bridgeOS",
    6: "macCatalyst",
    7: "iOSSimulator",
    8: "tvOSSimulator",
    9: "watchOSSimulator",
    10: "driverKit",
    11: "visionOS",
    12: "visionOSSimulator",
}


def http_range(url: str, start: int, end: int) -> bytes:
    request = urllib.request.Request(url, headers={"Range": f"bytes={start}-{end}"})
    with urllib.request.urlopen(request, timeout=120) as response:
        if response.status != 206:
            raise SystemExit(f"server ignored Range request (status {response.status})")
        return response.read()


def http_size(url: str) -> int:
    request = urllib.request.Request(url, method="HEAD")
    with urllib.request.urlopen(request, timeout=60) as response:
        return int(response.headers["Content-Length"])


def read_central_directory(url: str, size: int, tail_bytes: int = 8 << 20) -> dict[str, dict]:
    """Return {name: {offset, csize, usize, method}} from the ZIP central directory."""
    start = max(0, size - tail_bytes)
    tail = http_range(url, start, size - 1)
    base = start

    eocd = tail.rfind(b"PK\x05\x06")
    if eocd < 0:
        raise SystemExit("EOCD record not found in tail window")
    entries, cd_size, cd_off = struct.unpack_from("<HII", tail, eocd + 10)
    if cd_off == 0xFFFFFFFF or entries == 0xFFFF:
        raise SystemExit("ZIP64 central directory is not supported by this probe")

    pos = cd_off - base
    end = pos + cd_size
    if pos < 0 or end > len(tail):
        raise SystemExit("central directory outside tail window; raise tail_bytes")

    out: dict[str, dict] = {}
    while pos < end:
        if tail[pos:pos + 4] != b"PK\x01\x02":
            raise SystemExit(f"bad central-directory signature at {pos}")
        method = struct.unpack_from("<H", tail, pos + 10)[0]
        csize, usize = struct.unpack_from("<II", tail, pos + 20)
        nlen, elen, clen = struct.unpack_from("<HHH", tail, pos + 28)
        off = struct.unpack_from("<I", tail, pos + 42)[0]
        name = tail[pos + 46:pos + 46 + nlen].decode("utf-8", "replace")
        out[name] = {"offset": off, "csize": csize, "usize": usize, "method": method}
        pos += 46 + nlen + elen + clen
    return out


def inflate_entry(url: str, entry: dict, want: int) -> bytes:
    """Inflate the beginning of a deflated ZIP entry using a bounded Range request."""
    start = entry["offset"]
    # The local file header (30 + name + extra) precedes the deflate stream, so ask for a
    # little more than the compressed size to cover both headers and any slack.
    end = start + max(want, entry["csize"] + 1024) - 1
    local = http_range(url, start, end)
    nlen, elen = struct.unpack_from("<HH", local, 26)
    data = local[30 + nlen + elen:]
    if entry["method"] == 0:
        return data
    return zlib.decompressobj(-15).decompress(data)


def parse_fat(data: bytes) -> list[dict]:
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic not in (0xCAFEBABE, 0xCAFEBABF):
        return []
    count = struct.unpack_from(">I", data, 4)[0]
    slices = []
    for index in range(count):
        cputype, cpusub, off, size, align = struct.unpack_from(">iiIII", data, 8 + index * 20)
        slices.append(
            {"cputype": cputype, "cpusubtype": cpusub, "offset": off, "size": size, "align": align}
        )
    return slices


def parse_macho(data: bytes, offset: int) -> dict:
    magic = struct.unpack_from("<I", data, offset)[0]
    if magic not in (0xFEEDFACF,):
        return {"error": f"unexpected Mach-O magic 0x{magic:x}"}
    _, cputype, cpusub, filetype, ncmds, sizeofcmds, _, _ = struct.unpack_from(
        "<IiiIIIII", data, offset
    )
    cursor = offset + 32
    build = None
    dylibs = []
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, cursor)
        if size == 0:
            break
        if cmd == LC_BUILD_VERSION:
            platform, minos, sdk, ntools = struct.unpack_from("<IIII", data, cursor + 8)
            build = {
                "platform": PLATFORMS.get(platform, platform),
                "minos": version_tuple(minos),
                "sdk": version_tuple(sdk),
                "ntools": ntools,
            }
        elif cmd in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_ID_DYLIB):
            str_off = struct.unpack_from("<I", data, cursor + 8)[0]
            raw = data[cursor + str_off:cursor + size]
            dylibs.append(raw.split(b"\0", 1)[0].decode("utf-8", "replace"))
        cursor += size
    return {"cputype": cputype, "cpusubtype": cpusub, "filetype": filetype,
            "build_version": build, "dylibs": dylibs}


def version_tuple(value: int) -> str:
    return f"{value >> 16}.{(value >> 8) & 0xFF}.{value & 0xFF}"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--url", default=DEFAULT_URL)
    parser.add_argument("--output")
    args = parser.parse_args()

    report: dict = {"artifact_url": args.url, "probe": "http-range only; no full download"}
    report["artifact_bytes"] = size = http_size(args.url)
    entries = read_central_directory(args.url, size)
    report["zip_entries"] = len(entries)

    slices: dict[str, dict] = {}
    for name, entry in entries.items():
        parts = name.split("/")
        if len(parts) == 2 and parts[1] == "Info.plist" and name.startswith("VLCKit.xcframework/"):
            root_plist = plistlib.loads(inflate_entry(args.url, entry, entry["csize"]))
            slices = {
                lib["LibraryIdentifier"]: {
                    "platform": lib.get("SupportedPlatform"),
                    "variant": lib.get("SupportedPlatformVariant", "device"),
                    "architectures": lib.get("SupportedArchitectures"),
                }
                for lib in root_plist.get("AvailableLibraries", [])
            }
            break
    report["slices"] = slices

    sim_name = "VLCKit.xcframework/ios-arm64_x86_64-simulator/VLCKit.framework/VLCKit"
    sim_entry = entries.get(sim_name)
    if not sim_entry:
        print(f"missing expected entry {sim_name}", file=sys.stderr)
        return 2

    head = inflate_entry(args.url, sim_entry, 64 << 10)
    fat = parse_fat(head)
    report["simulator_fat_slices"] = fat
    report["simulator_slice_detail"] = []
    for entry_slice in fat:
        if entry_slice["offset"] + 4096 <= len(head):
            detail = parse_macho(head, entry_slice["offset"])
            detail["arch"] = {16777223: "x86_64", 16777228: "arm64"}.get(
                entry_slice["cputype"], str(entry_slice["cputype"])
            )
            report["simulator_slice_detail"].append(detail)

    report["simulator_binary_uncompressed_bytes"] = sim_entry["usize"]
    report["simulator_binary_compressed_bytes"] = sim_entry["csize"]

    text = json.dumps(report, indent=2, sort_keys=False)
    if args.output:
        with open(args.output, "w", encoding="utf-8") as handle:
            handle.write(text + "\n")
        print(f"wrote {args.output}")
    else:
        print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
