#!/usr/bin/env python3
"""Validate apps/07-people-in-space/xtool.yml against the pinned PeopleInSpace tree.

Checks the manifest is internally consistent AND that the values it mirrors from the
application's own Xcode project still hold at that revision. Run from anywhere:

    python3 validate_manifest.py apps/07-people-in-space/xtool.yml <app-checkout>
"""

import json
import sys
from pathlib import Path

import yaml


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    manifest_path = Path(argv[1])
    app_root = Path(argv[2])
    data = yaml.safe_load(manifest_path.read_text())

    assert data["version"] == 2, "manifest must be xtool.yml version 2"
    assert data["product"] == "PeopleInSpace"
    assert data["bundleID"] == "dev.johnoreilly.peopleinspace"
    assert "frameworks" not in data, (
        "no Obj-C framework exists at this revision; Swift Export output is supplied "
        "through host.extraSwiftFlags/extraLinkerFlags"
    )

    host = data["host"]
    assert host["deploymentTarget"] == "18.0", "Swift Export requires iOS 18+"
    missing = [src for src in host["sources"] if not (app_root / src).is_file()]
    assert not missing, f"manifest sources missing from the pinned tree: {missing}"
    assert (app_root / host["infoPath"]).is_file(), "Info.plist missing"
    for entry in host.get("assetCatalogs", []):
        assert (app_root / entry).is_dir(), f"missing asset catalog {entry}"
    for flag in host.get("extraSwiftFlags", []):
        assert flag.startswith("-") or flag.startswith(".option-a/"), flag
    for flag in host.get("extraLinkerFlags", []):
        assert flag.startswith("-") or flag.startswith(".option-a/"), flag

    pbx = (app_root / "PeopleInSpaceSwiftUI/PeopleInSpaceSwiftUI.xcodeproj/project.pbxproj").read_text()
    assert "PRODUCT_BUNDLE_IDENTIFIER = dev.johnoreilly.peopleinspace;" in pbx, "bundle id drifted"
    assert "IPHONEOS_DEPLOYMENT_TARGET = 18.0;" in pbx, "deployment target drifted"
    assert "-lsqlite3" in pbx, "the app no longer links sqlite3"
    assert ":ios-export:embedSwiftExportForXcode" in pbx, "the Xcode phase changed"

    ios_export = (app_root / "ios-export/build.gradle.kts").read_text()
    assert "xcodeIntegration" in ios_export, "Swift Export integration changed"
    common = (app_root / "common/build.gradle.kts").read_text()
    assert "iosSimulatorArm64()" in common and "iosArm64()" in common

    print(json.dumps({"manifest": manifest_path.name, "sources": len(host["sources"]), "validated": True}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
