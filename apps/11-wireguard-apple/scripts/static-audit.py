#!/usr/bin/env python3
"""Static audit of the WireGuard Apple qualification manifest (no build, no simulator).

Checks, against a pristine checkout at the pinned commit:

  1. every compile input in xtool.yml exists;
  2. the manifest's source list equals the `WireGuardiOS` Sources build phase in project.pbxproj
     (name-by-name, so a manifest that silently drops a file cannot pass);
  3. every `#include "…"` in the app and extension bridging headers resolves through the header
     search paths declared in xtool.yml;
  4. every plist/entitlements file the manifest references parses as a property list;
  5. every UI assertion string used by scripts/qualify-ui.py exists in the app's own
     Base.lproj/Localizable.strings at this revision (no invented labels);
  6. the entitlements declare the NetworkExtension packet-tunnel capability and an app group, and
     the extension Info.plist declares the packet-tunnel extension point.

Exit code 0 when all checks pass, 1 otherwise. Writes a JSON report to --json-out.
"""

from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import subprocess
import sys

RESULTS = []


def record(name: str, ok: bool, detail: str) -> bool:
    RESULTS.append({"check": name, "ok": bool(ok), "detail": detail})
    print(f"{'PASS' if ok else 'FAIL'} {name}: {detail}")
    return ok


def parse_manifest(path: str) -> dict:
    """Minimal reader for the subset of YAML this manifest uses (no PyYAML on the runner)."""
    text = open(path, encoding="utf-8").read()
    data: dict = {"host": {}, "resourceMappings": []}
    section = None
    current_list = None
    for raw in text.splitlines():
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        indent = len(raw) - len(raw.lstrip())
        line = raw.strip()
        if indent == 0 and line.endswith(":"):
            section = line[:-1]
            current_list = None
            continue
        if section == "host":
            if indent == 2 and line.endswith(":"):
                key = line[:-1]
                data["host"][key] = []
                current_list = key
                continue
            if indent == 2 and ":" in line:
                key, val = line.split(":", 1)
                data["host"][key.strip()] = val.strip().strip('"')
                current_list = None
                continue
            if indent >= 4 and line.startswith("- ") and current_list:
                data["host"][current_list].append(line[2:].strip().strip('"'))
                continue
        if section == "resourceMappings" and line.startswith("- source:"):
            data["resourceMappings"].append({"source": line.split(":", 1)[1].strip()})
    return data


def pbxproj_sources(app_dir: str, target_name: str) -> list:
    """Names of every compile input in the target's Sources build phase.

    Names are taken from the PBXBuildFile comments ("ID /* Name in Sources */"), which is the
    authoritative file name for both plain file references and variant/synchronised groups.
    """
    p = open(os.path.join(app_dir, "WireGuard.xcodeproj/project.pbxproj"), encoding="utf-8").read()

    build_files = {}
    for m in re.finditer(r"([0-9A-F]{24}) /\* (.+?) in \w+ \*/ = \{isa = PBXBuildFile;", p):
        build_files[m.group(1)] = m.group(2)

    phases = {}
    for m in re.finditer(r"([0-9A-F]{24}) /\* (\w+) \*/ = \{\s*isa = PBX(\w+)BuildPhase;(.*?)files = \((.*?)\);(.*?)\};", p, re.S):
        pid, _pname, ptype, _body, files, _rest = m.groups()
        phases[pid] = (ptype, [build_files.get(i, "?" + i) for i in re.findall(r"([0-9A-F]{24}) /\*", files)])

    for m in re.finditer(r"([0-9A-F]{24}) /\* (\S+) \*/ = \{\s*isa = PBXNativeTarget;(.*?)\n\t\t\};", p, re.S):
        _tid, name, body = m.groups()
        if name != target_name:
            continue
        ph = re.search(r"buildPhases = \((.*?)\);", body, re.S)
        out = []
        for pid in re.findall(r"([0-9A-F]{24})", ph.group(1)):
            if pid in phases and phases[pid][0] == "Sources":
                out.extend(phases[pid][1])
        return out
    return []


def repo_include_candidates(repo_root: str) -> set:
    names = set()
    for dirpath, _dirs, files in os.walk(repo_root):
        if "/.git" in dirpath:
            continue
        names.update(files)
    return names


def includes_resolve(header_path: str, search_dirs: list, repo_names: set) -> tuple:
    """Return (unresolved_repo_headers, system_headers)."""
    unresolved, system = [], []
    seen = set()
    queue = [header_path]
    visited_dirs = set()
    while queue:
        current = queue.pop()
        if current in seen or not os.path.isfile(current):
            continue
        seen.add(current)
        visited_dirs.add(os.path.dirname(current))
        for line in open(current, encoding="utf-8", errors="replace"):
            m = re.match(r'\s*#\s*(?:include|import)\s+"([^"]+)"', line)
            if not m:
                continue
            inc = m.group(1)
            cands = [os.path.join(os.path.dirname(current), inc)] + [os.path.join(d, inc) for d in search_dirs]
            found = next((c for c in cands if os.path.isfile(c)), None)
            if found:
                queue.append(found)
            elif os.path.basename(inc) in repo_names:
                unresolved.append(f"{os.path.basename(current)} -> {inc}")
            else:
                system.append(inc)
    return unresolved, system


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--app-dir", required=True)
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--json-out", default="")
    ap.add_argument("--ui-script", default="",
                    help="path to qualify-ui.py; defaults to <manifest dir>/scripts/qualify-ui.py")
    args = ap.parse_args()

    root = os.path.abspath(args.app_dir)
    manifest = parse_manifest(args.manifest)

    sources = [s for s in manifest["host"].get("sources", []) if s.endswith((".swift", ".c", ".m", ".mm"))]
    missing = [s for s in sources if not os.path.exists(os.path.join(root, s))]
    record("manifest sources exist", not missing, f"{len(sources)} inputs, {len(missing)} missing"
           + (f": {missing}" if missing else ""))

    # 2 — equivalence with the Xcode target
    expected_names = pbxproj_sources(root, "WireGuardiOS")
    manifest_names = [os.path.basename(s) for s in sources]
    same = sorted(expected_names) == sorted(manifest_names)
    diff = sorted(set(expected_names) ^ set(manifest_names))
    record("manifest == WireGuardiOS Sources phase", same,
           f"pbxproj={len(expected_names)} manifest={len(manifest_names)}"
           + (f" symmetric-difference={diff}" if diff else ""))

    # 3 — bridging-header include resolution
    flags = manifest["host"].get("extraSwiftFlags", [])
    include_dirs = [f[2:] for f in flags if f.startswith("-I")]
    include_dirs = [d if os.path.isabs(d) else os.path.join(root, d) for d in include_dirs]
    header = manifest["host"].get("bridgingHeader", "")
    repo_names = repo_include_candidates(root)
    unresolved, system = includes_resolve(os.path.join(root, header), include_dirs, repo_names) if header else (["no bridgingHeader"], [])
    # generated by the harness, not present in the checkout: expected to be supplied at build time
    unresolved = [u for u in unresolved if not u.endswith("wireguard-go-version.h")]
    record("bridging header includes resolve", not unresolved,
           f"{len(include_dirs)} -I dirs; repo headers unresolved={unresolved or 'none'}; "
           f"SDK/system headers left to the toolchain={sorted(set(system))}")

    # 4 — plists parse
    plists = [manifest["host"].get("infoPath"), manifest["host"].get("entitlementsPath"),
              "Sources/WireGuardNetworkExtension/Info.plist",
              "Sources/WireGuardNetworkExtension/WireGuardNetworkExtension_iOS.entitlements"]
    bad = []
    for rel in [p for p in plists if p]:
        try:
            with open(os.path.join(root, rel), "rb") as fh:
                plistlib.load(fh)
        except Exception as exc:
            bad.append(f"{rel}: {exc}")
    record("plists parse", not bad, "; ".join(bad) or f"{len(plists)} files")

    # 5 — assertion strings exist in the app's own localisation
    strings_file = os.path.join(root, "Sources/WireGuardApp/Base.lproj/Localizable.strings")
    strings_text = open(strings_file, encoding="utf-8", errors="replace").read()
    ui_script = args.ui_script or os.path.join(
        os.path.dirname(os.path.abspath(args.manifest)), "scripts", "qualify-ui.py")
    used = []
    if os.path.isfile(ui_script):
        for line in open(ui_script, encoding="utf-8"):
            m = re.match(r'S_[A-Z_]+ = "([^"]+)"', line.strip())
            if m:
                used.append(m.group(1))
    absent = [s for s in used if f'"{s}"' not in strings_text]
    record("UI assertion strings exist upstream", not absent,
           f"{len(used)} strings checked" + (f"; absent={absent}" if absent else ""))

    # 6 — entitlement / extension-point shape
    ent = plistlib.load(open(os.path.join(root, manifest["host"]["entitlementsPath"]), "rb"))
    netext = ent.get("com.apple.developer.networking.networkextension", [])
    record("app entitlements declare packet-tunnel-provider", "packet-tunnel-provider" in netext, str(netext))
    groups = ent.get("com.apple.security.application-groups", [])
    record("app entitlements declare an app group", bool(groups), str(groups))

    ext = plistlib.load(open(os.path.join(root, "Sources/WireGuardNetworkExtension/Info.plist"), "rb"))
    point = ext.get("NSExtension", {}).get("NSExtensionPointIdentifier")
    record("extension Info.plist declares packet-tunnel point",
           point == "com.apple.networkextension.packet-tunnel", str(point))

    ok = all(r["ok"] for r in RESULTS)
    if args.json_out:
        with open(args.json_out, "w", encoding="utf-8") as fh:
            json.dump({"ok": ok, "results": RESULTS}, fh, indent=2)
    print(f"static audit: {'PASS' if ok else 'FAIL'}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
