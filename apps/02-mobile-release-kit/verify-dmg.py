#!/usr/bin/env python3
"""Verify a zero-root Apple UDIF `.dmg` produced by `xtool dmg` on Linux.

Checks the 512-byte `koly` trailer, the XML `blkx` table, the CRC-32 over the data
fork, and extracts the raw filesystem image so the caller can inspect the volume
contents with xorriso.

Usage: verify-dmg.py <image.dmg> [raw-image-out]

Prints key=value lines; exits non-zero if a structural check fails.
"""

from __future__ import annotations

import plistlib
import struct
import sys
import zlib

TRAILER = 512


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: verify-dmg.py <image.dmg> [raw-image-out]")
        return 2
    path = sys.argv[1]
    raw_out = sys.argv[2] if len(sys.argv) > 2 else ""

    data = open(path, "rb").read()
    failures: list[str] = []

    def check(ok: bool, name: str, detail: str = "") -> None:
        print(f"{name}={'ok' if ok else 'FAIL'}{(' ' + detail) if detail else ''}")
        if not ok:
            failures.append(name)

    print(f"dmg_bytes={len(data)}")
    if len(data) < TRAILER:
        check(False, "size_at_least_trailer")
        return 1

    trailer = data[-TRAILER:]
    check(trailer[0:4] == b"koly", "koly_signature", repr(trailer[0:4]))

    version = struct.unpack(">I", trailer[4:8])[0]
    header_size = struct.unpack(">I", trailer[8:12])[0]
    flags = struct.unpack(">I", trailer[12:16])[0]
    print(f"koly_version={version} koly_header_size={header_size} koly_flags=0x{flags:08x}")
    check(header_size == TRAILER, "koly_header_size_512", str(header_size))

    data_fork_off = struct.unpack(">Q", trailer[24:32])[0]
    data_fork_len = struct.unpack(">Q", trailer[32:40])[0]
    print(f"data_fork_offset={data_fork_off} data_fork_length={data_fork_len}")

    dc_type = struct.unpack(">I", trailer[80:84])[0]
    dc_size = struct.unpack(">I", trailer[84:88])[0]
    dc_value = struct.unpack(">I", trailer[88:92])[0]
    print(f"data_checksum_type={dc_type} data_checksum_size={dc_size} data_checksum=0x{dc_value:08x}")
    check(dc_type == 2, "data_checksum_type_crc32", str(dc_type))

    xml_off = struct.unpack(">Q", trailer[216:224])[0]
    xml_len = struct.unpack(">Q", trailer[224:232])[0]
    image_variant = struct.unpack(">I", trailer[488:492])[0]
    sector_count = struct.unpack(">Q", trailer[492:500])[0]
    print(f"xml_offset={xml_off} xml_length={xml_len}")
    print(f"image_variant={image_variant} sector_count={sector_count}")

    fork = data[data_fork_off : data_fork_off + data_fork_len]
    print(f"fork_bytes={len(fork)}")
    check(len(fork) == data_fork_len, "fork_length_matches", f"{len(fork)}")
    check(len(fork) % 512 == 0, "fork_sector_aligned")
    # HFS+ puts its volume header at offset 1024; a xorriso ISO9660 volume has
    # "CD001" at 0x8001. Either is a valid payload for this container.
    hfs_plus = fork[1024:1026] == b"H+"
    iso9660 = fork[32769:32774] == b"CD001"
    print(f"volume_signature_hfs_plus={hfs_plus} volume_signature_iso9660={iso9660}")
    check(hfs_plus or iso9660, "fork_has_known_volume_signature",
          f"hfs_plus={hfs_plus} iso9660={iso9660}")

    actual = zlib.crc32(fork) & 0xFFFFFFFF
    print(f"recomputed_crc32=0x{actual:08x}")
    check(actual == dc_value, "koly_crc32_matches", f"0x{actual:08x} vs 0x{dc_value:08x}")

    xml = data[xml_off : xml_off + xml_len]
    try:
        plist = plistlib.loads(xml)
    except Exception as exc:  # noqa: BLE001
        check(False, "xml_plist_parses", str(exc))
        return 1
    check(True, "xml_plist_parses")
    print(f"xml_keys={sorted(plist.keys())}")

    blocks = plist.get("resource-fork", {}).get("blkx", [])
    check(len(blocks) >= 1, "blkx_present", str(len(blocks)))
    if blocks:
        block = blocks[0]
        payload = block["Data"]
        check(payload[0:4] == b"mish", "blkx_mish_magic", repr(payload[0:4]))
        bversion = struct.unpack(">I", payload[4:8])[0]
        first_sector = struct.unpack(">Q", payload[8:16])[0]
        sectors = struct.unpack(">Q", payload[16:24])[0]
        b_offset = struct.unpack(">Q", payload[24:32])[0]
        buffers = struct.unpack(">I", payload[32:36])[0]
        print(f"blkx_version={bversion} first_sector={first_sector} sectors={sectors} "
              f"data_offset={b_offset} buffers={buffers}")
        csum_type, csum_size, csum_val = struct.unpack(">III", payload[64:76])
        print(f"blkx_checksum_type={csum_type} size={csum_size} value=0x{csum_val:08x}")
        check(csum_type == 2, "blkx_checksum_type_crc32", str(csum_type))
        check(csum_val == actual, "blkx_crc32_matches", f"0x{csum_val:08x}")
        # Chunk entry: type(4) comment(4) sector(8) count(8) skip(8) compressed(8) = 40 bytes.
        chunk = struct.unpack(">IIQQQQ", payload[204 : 204 + 40])
        print(f"chunk0_type=0x{chunk[0]:08x} chunk0_sector={chunk[2]} chunk0_count={chunk[3]} "
              f"chunk0_skip={chunk[4]} chunk0_compressed={chunk[5]}")
        check(chunk[0] == 0x00000001, "chunk0_is_raw_copy", f"0x{chunk[0]:08x}")

    if raw_out:
        with open(raw_out, "wb") as handle:
            handle.write(fork)
        print(f"raw_image={raw_out}")

    print(f"verdict={'PASS' if not failures else 'FAIL'}")
    if failures:
        print(f"failures={','.join(failures)}")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
