#!/usr/bin/env python3
"""Read-only static qualification audit for organicmaps/organicmaps (iOS).

Runs entirely offline against a checkout of the pinned revision and writes
``facts.json`` plus a Markdown summary.  The assertions encode what the
qualification report relies on, so a drift in the upstream tree fails the job
instead of silently changing the verdict.

Usage: python3 static_audit.py <organicmaps-root> <output-dir>
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path

PINNED_SHA = "389c466cf6c90d229cf2256b011a822fe6f36cee"

EXPECTED = {
    "project_count": 43,
    "native_target_count": 72,
    "metal_shaders": 14,
    "swift_files": 412,
    "objcxx_files": 127,
    "submodules": 23,
}


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def find_files(root: Path, suffix: str, base: str | None = None):
    top = root / base if base else root
    return sorted(p for p in top.rglob(f"*{suffix}") if ".git" not in p.parts)


def count_in(root: Path, suffix: str, base: str | None = None) -> int:
    return len(find_files(root, suffix, base))


def grep_count(paths, pattern: str) -> int:
    rx = re.compile(pattern)
    return sum(1 for path in paths if rx.search(read(path)))


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    root = Path(sys.argv[1]).resolve()
    out = Path(sys.argv[2]).resolve()
    out.mkdir(parents=True, exist_ok=True)

    pbxprojs = find_files(root, "project.pbxproj")
    pbx_text = "\n".join(read(p) for p in pbxprojs)
    targets = re.findall(
        r"/\* .*? \*/ = \{\s*isa = PBXNativeTarget;.*?\n\t\t\};", pbx_text, re.S
    )
    product_types = sorted(
        set(re.findall(r'productType = "([^"]+)";', pbx_text))
    )

    info_plist = root / "iphone/Maps/OMaps.plist"
    plist = read(info_plist) if info_plist.exists() else ""
    entitlements = read(root / "iphone/Maps/OMaps-Release.entitlements")
    common_xcconfig = read(root / "xcode/common.xcconfig")
    ios_ci = read(root / ".github/workflows/ios-check.yaml")
    shader_pool = root / "libs/shaders/metal_program_pool.mm"
    eagl = root / "iphone/Maps/Core/MapRendering/EAGLView.mm"

    swift = find_files(root, ".swift", "iphone")
    objcxx = find_files(root, ".mm", "iphone")

    facts = {
        "application": "organicmaps/organicmaps",
        "repo_url": "https://github.com/organicmaps/organicmaps",
        "pinned_sha": subprocess.check_output(
            ["git", "-C", str(root), "rev-parse", "HEAD"], text=True
        ).strip(),
        "license": "Apache-2.0 (LICENSE -> LICENSES/Apache-2.0.txt); map data separate (DATA_LICENSE.txt)",
        "project_count": len(pbxprojs),
        "native_target_count": len(targets),
        "product_types": product_types,
        "metal_library_target": "com.apple.product-type.metal-library" in product_types,
        "metal_shaders": count_in(root, ".metal", "libs/shaders/Metal"),
        "glsl_shaders": count_in(root, ".glsl", "libs/shaders/GL"),
        "swift_files": len(swift),
        "objcxx_files": len(objcxx),
        "objc_files": count_in(root, ".m", "iphone"),
        "headers_iphone": count_in(root, ".h", "iphone"),
        "cpp_files_libs": count_in(root, ".cpp", "libs"),
        "hpp_files_libs": count_in(root, ".hpp", "libs"),
        "storyboards": count_in(root, ".storyboard", "iphone"),
        "xibs": count_in(root, ".xib", "iphone"),
        "xcassets": count_in(root, ".xcassets", "iphone"),
        "localizations": len(
            [p for p in find_files(root, ".lproj", "iphone") if p.is_dir()]
        ),
        "submodules": len(re.findall(r"^\[submodule", read(root / ".gitmodules"), re.M)),
        "swiftpm_manifest": (root / "Package.swift").exists(),
        "cocoapods_manifest": (root / "Podfile").exists(),
        "carthage_manifest": (root / "Cartfile").exists(),
        "cmake_ios_supported": "CMAKE_SYSTEM_NAME\" STREQUAL \"iOS\""
        in read(root / "cmake/OmimPlatform.cmake"),
        "ci_uses_xcodebuild": "xcodebuild build" in ios_ci,
        "ci_workspace": "xcode/omim.xcworkspace" in ios_ci,
        "ci_scheme_OMaps": "OMaps" in ios_ci,
        "ci_downloads_metal_toolchain": "downloadComponent MetalToolchain" in ios_ci,
        "bridging_header": 'SWIFT_OBJC_BRIDGING_HEADER = "Bridging-Header.h"' in pbx_text,
        "swift_bridge_header_name": 'SWIFT_OBJC_INTERFACE_HEADER_NAME = SwiftBridge.h' in pbx_text,
        "swift_version": re.search(r"SWIFT_VERSION = ([0-9.]+);", common_xcconfig).group(1)
        if re.search(r"SWIFT_VERSION = ([0-9.]+);", common_xcconfig)
        else None,
        "cxx_standard": "c++23" if "CLANG_CXX_LANGUAGE_STANDARD = c++23" in common_xcconfig else None,
        "app_deployment_target": sorted(
            set(re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+);", pbx_text))
        ),
        "bundle_ids": sorted(
            set(
                re.findall(
                    r"PRODUCT_BUNDLE_IDENTIFIER = ([^;\n]+);", pbx_text
                )
            )
        ),
        "static_libs_linked": sorted(
            set(re.findall(r"lib[A-Za-z0-9_+.-]+\.a", pbx_text))
        ),
        "metallib_loaded_from_bundle": "pathForResource:@\"shaders_metal\" ofType:@\"metallib\""
        in read(shader_pool),
        "metal_device_probe": "MTLCreateSystemDefaultDevice()" in read(eagl),
        "opengles_fallback": "kEAGLRenderingAPIOpenGLES3" in read(eagl),
        "preferred_api_setting": True
        if "kPreferredGraphicsAPI" in read(root / "libs/map/framework.cpp")
        else False,
        "url_schemes": sorted(set(re.findall(r"<string>(mapswithme|mapsme|ge0|geo|om)</string>", plist))),
        "entitlement_keys": sorted(
            set(re.findall(r"<key>([^<]+)</key>", entitlements))
        ),
        "info_plist_document_types": [
            name
            for name in re.findall(
                r"<key>CFBundleTypeName</key>\s*<string>([^<]+)</string>", plist
            )
        ],
        "cmake_presets_xcode_macos_only": "Needed for dev_sandbox + Metal shader development on macOS"
        in read(root / "CMakePresets.json"),
    }

    mismatches = [
        f"{key}: expected {value}, found {facts.get(key)}"
        for key, value in EXPECTED.items()
        if facts.get(key) != value
    ]
    facts["assertion_mismatches"] = mismatches
    facts["pinned_sha_matches"] = facts["pinned_sha"] == PINNED_SHA

    (out / "facts.json").write_text(json.dumps(facts, indent=1) + "\n", encoding="utf-8")

    lines = [
        "# Organic Maps static audit",
        "",
        f"- revision: `{facts['pinned_sha']}` (pinned: `{PINNED_SHA}`)",
        f"- Xcode projects / native targets: **{facts['project_count']} / {facts['native_target_count']}**",
        f"- product types: `{', '.join(facts['product_types'])}`",
        f"- Metal shaders / GLSL shaders: **{facts['metal_shaders']} / {facts['glsl_shaders']}**",
        f"- Swift / ObjC++ / ObjC (iPhone app): **{facts['swift_files']} / {facts['objcxx_files']} / {facts['objc_files']}**",
        f"- storyboards / xibs / xcassets / localizations: {facts['storyboards']} / {facts['xibs']} / {facts['xcassets']} / {facts['localizations']}",
        f"- submodules: **{facts['submodules']}**; SwiftPM manifest: **{facts['swiftpm_manifest']}**; CocoaPods: **{facts['cocoapods_manifest']}**",
        f"- CI: xcodebuild={facts['ci_uses_xcodebuild']}, workspace={facts['ci_workspace']}, Metal toolchain download={facts['ci_downloads_metal_toolchain']}",
        f"- metal library target: **{facts['metal_library_target']}**; metallib loaded from bundle: **{facts['metallib_loaded_from_bundle']}**",
        f"- `static_assertions`: {'PASS' if not mismatches else 'FAIL'}",
    ]
    if mismatches:
        lines += ["", "## Mismatches", ""] + [f"- {m}" for m in mismatches]
    (out / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    print("\n".join(lines))
    return 0 if not mismatches and facts["pinned_sha_matches"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
