#!/usr/bin/env python3
"""Write the run-specific external manifest for PeopleInSpace.

    write-manifest.py <manifest-template> <app-root> <swift-export-stage>

Takes the committed manifest (apps/07-people-in-space/xtool.yml) and points the host compile
at the Swift Export artifacts this run produced: the assembled Swift modules, their
Objective-C module maps, the Kotlin/Native static archive and the compiled object files.
No application file is touched.
"""

import os
import sys
from pathlib import Path

import yaml


def main(argv):
    if len(argv) != 4:
        print(__doc__, file=sys.stderr)
        return 2
    manifest_src, app_root, stage = Path(argv[1]), Path(argv[2]), Path(argv[3])
    data = yaml.safe_load(manifest_src.read_text())
    host = data["host"]

    modules_dir = stage / "swift-modules"
    bundle = os.environ.get("SWIFT_SDK_BUNDLE", "")
    resource_dir = f"{bundle}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
    flags = ["-resource-dir", resource_dir, "-Xfrontend", "-enable-cross-import-overlays",
             "-I", str(modules_dir)]
    flag_file = modules_dir / "include-flags.txt"
    if flag_file.is_file():
        flags += [line for line in flag_file.read_text().splitlines() if line.strip()]
    host["extraSwiftFlags"] = flags

    archive = stage / "libPeopleInSpaceShared.a"
    objects = sorted(str(p) for p in modules_dir.glob("*.o")) if modules_dir.is_dir() else []
    if archive.is_file():
        host["extraLinkerFlags"] = objects + [str(archive)]
        libs = [lib for lib in host.get("linkedLibraries", []) if lib != "sqlite3"]
        host["linkedLibraries"] = libs + ["sqlite3"]

    (app_root / "xtool.yml").write_text(yaml.safe_dump(data, sort_keys=False))
    print(f"manifest written: sources={len(host['sources'])} objects={len(objects)} "
          f"archive={archive.is_file()} modules={modules_dir.is_dir()}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
