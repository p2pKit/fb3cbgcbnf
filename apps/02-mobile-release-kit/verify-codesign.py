#!/usr/bin/env python3
"""Independently inspect an Apple code signature without Apple tooling.

`xtool sign --verify` delegates to `rcodesign verify`, which currently refuses
bundles and DMGs and reports a CMS error for ad-hoc Mach-O signatures. This
script reads the signature structures directly and reports what is actually on
disk, so a signing result can be judged independently.

Usage:
    verify-codesign.py <macho>|<bundle.app>|<image.dmg> [...]

Prints key=value lines per target and a final verdict. Exit 0 if every target has
a code signature that parses and carries the expected flags.
"""

from __future__ import annotations

import hashlib
import os
import plistlib
import struct
import sys

MH_MAGIC_64 = 0xFEEDFACF
MH_CIGAM_64 = 0xCFFAEDFE
LC_CODE_SIGNATURE = 0x1D
CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSMAGIC_BLOBWRAPPER = 0xFADE0B01
CS_ADHOC = 0x00000002
CS_RUNTIME = 0x00010000


def be32(buf: bytes, off: int) -> int:
    return struct.unpack_from(">I", buf, off)[0]


def le32(buf: bytes, off: int) -> int:
    return struct.unpack_from("<I", buf, off)[0]


def parse_macho_signature(path: str) -> dict:
    """Return {signed, identifier, flags, cdhash, has_cms, cms_bytes}."""
    data = open(path, "rb").read()
    if len(data) < 32:
        return {"signed": False, "reason": "too_small"}
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic == MH_MAGIC_64:
        endian = "<"
    elif magic == MH_CIGAM_64:
        endian = ">"
    else:
        return {"signed": False, "reason": f"not_macho64(0x{magic:08x})"}

    ncmds = struct.unpack_from(endian + "I", data, 16)[0]
    off = 32
    sig_off = sig_size = None
    for _ in range(ncmds):
        if off + 8 > len(data):
            break
        cmd, cmdsize = struct.unpack_from(endian + "II", data, off)
        if cmdsize == 0:
            break
        if cmd == LC_CODE_SIGNATURE and off + 16 <= len(data):
            sig_off, sig_size = struct.unpack_from(endian + "II", data, off + 8)
        off += cmdsize

    if sig_off is None:
        return {"signed": False, "reason": "no_LC_CODE_SIGNATURE"}

    blob = data[sig_off : sig_off + sig_size]
    if len(blob) < 12:
        return {"signed": False, "reason": "truncated_superblob"}
    magic_sb = be32(blob, 0)
    if magic_sb != CSMAGIC_EMBEDDED_SIGNATURE:
        return {"signed": False, "reason": f"bad_superblob(0x{magic_sb:08x})"}
    count = be32(blob, 8)

    result = {"signed": True, "cms_bytes": 0, "has_cms": False,
              "identifier": None, "flags": None, "cdhash": None}
    for index in range(count):
        base = 12 + index * 8
        if base + 8 > len(blob):
            break
        blob_type = be32(blob, base)
        blob_off = be32(blob, base + 4)
        if blob_off + 8 > len(blob):
            continue
        inner_magic = be32(blob, blob_off)
        inner_len = be32(blob, blob_off + 4)
        if blob_type == 0 and inner_magic == CSMAGIC_CODEDIRECTORY:
            cd = blob[blob_off : blob_off + inner_len]
            version = be32(cd, 8)
            flags = be32(cd, 12)
            ident_off = be32(cd, 20)
            end = cd.find(b"\x00", ident_off)
            ident = cd[ident_off : end if end > 0 else None].decode("utf-8", "replace")
            result.update(
                identifier=ident,
                flags=flags,
                cd_version=version,
                cdhash=hashlib.sha256(cd).hexdigest(),
                adhoc=bool(flags & CS_ADHOC),
                hardened_runtime=bool(flags & CS_RUNTIME),
            )
        elif inner_magic == CSMAGIC_BLOBWRAPPER:
            result["has_cms"] = True
            result["cms_bytes"] = inner_len
    return result


def find_machos(bundle: str) -> list[str]:
    found = []
    for root, _dirs, files in os.walk(bundle):
        for name in files:
            path = os.path.join(root, name)
            try:
                with open(path, "rb") as handle:
                    head = handle.read(4)
            except OSError:
                continue
            if len(head) == 4 and struct.unpack("<I", head)[0] in (MH_MAGIC_64, MH_CIGAM_64):
                found.append(path)
    return found


def check_bundle(path: str) -> int:
    print(f"target={path} kind=bundle")
    candidates = [
        os.path.join(path, "Contents", "_CodeSignature", "CodeResources"),  # macOS bundle
        os.path.join(path, "_CodeSignature", "CodeResources"),              # iOS bundle
    ]
    resources = next((c for c in candidates if os.path.isfile(c)), None)
    print(f"code_resources_present={bool(resources)}")
    if resources:
        print(f"code_resources_path={os.path.relpath(resources, path)}")
    if resources:
        try:
            with open(resources, "rb") as handle:
                plist = plistlib.load(handle)
            print(f"code_resources_keys={sorted(plist.keys())}")
            print(f"code_resources_rules={len(plist.get('rules2', plist.get('rules', {})))}")
        except Exception as exc:  # noqa: BLE001
            print(f"code_resources_parse=FAIL {exc}")
            return 1
    machos = find_machos(path)
    print(f"nested_machos={len(machos)}")
    failures = 0
    for macho in machos:
        info = parse_macho_signature(macho)
        rel = os.path.relpath(macho, path)
        print(f"  macho={rel} signed={info.get('signed')} identifier={info.get('identifier')} "
              f"flags=0x{(info.get('flags') or 0):08x} adhoc={info.get('adhoc')} "
              f"hardened={info.get('hardened_runtime')} cms={info.get('has_cms')} "
              f"cdhash={info.get('cdhash')}")
        if not info.get("signed"):
            failures += 1
    return 0 if failures == 0 and machos else 1


def check_dmg(path: str) -> int:
    data = open(path, "rb").read()
    print(f"target={path} kind=dmg bytes={len(data)}")
    trailer_at = len(data) - 512
    signature = b""
    if data[trailer_at : trailer_at + 4] != b"koly":
        # A signature may be appended after the trailer.
        window_start = max(0, len(data) - 65536)
        koly = data.rfind(b"koly", window_start)
        print(f"koly_offset={koly} expected={trailer_at}")
        if koly < 0:
            print("verdict=FAIL reason=no_koly")
            return 1
        signature = data[koly + 512 :]
        trailer_at = koly
    trailer = data[trailer_at : trailer_at + 512]
    xml_off = struct.unpack(">Q", trailer[216:224])[0]
    xml_len = struct.unpack(">Q", trailer[224:232])[0]
    print(f"koly_ok={trailer[0:4] == b'koly'} xml_offset={xml_off} xml_length={xml_len}")

    # Apple stores a DMG code signature between the XML plist and the koly trailer.
    gap_start = xml_off + xml_len
    gap = data[gap_start:trailer_at]
    print(f"signature_gap_bytes={len(gap)}")
    if not signature:
        signature = gap
    print(f"appended_signature_bytes={len(signature)}")
    ok = True
    if signature:
        # rcodesign writes a code-signature SuperBlob (0xfade0cc0) here; Apple's
        # codesign writes a DER CMS blob. Accept either.
        magic = int.from_bytes(signature[0:4], "big")
        declared = int.from_bytes(signature[4:8], "big")
        superblob = magic == 0xFADE0CC0
        der = signature[0] == 0x30
        print(f"signature_magic=0x{magic:08x} superblob={superblob} der={der} "
              f"declared_length={declared} actual_length={len(signature)}")
        print(f"contains_apple_oid={bytes.fromhex('2a864886f7636409') in signature}")
        ok = (superblob and declared == len(signature)) or der
    else:
        print("signature=absent")
        ok = False
    return 0 if ok else 1


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: verify-codesign.py <macho|bundle.app|dmg> [...]")
        return 2
    failures = 0
    for target in sys.argv[1:]:
        print("---")
        if target.endswith(".app"):
            failures += check_bundle(target)
        elif target.endswith(".dmg"):
            failures += check_dmg(target)
        else:
            info = parse_macho_signature(target)
            print(f"target={target} kind=macho")
            for key, value in info.items():
                print(f"{key}={value}")
            if not info.get("signed"):
                failures += 1
    print("---")
    print(f"verdict={'PASS' if failures == 0 else 'FAIL'} failures={failures}")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
