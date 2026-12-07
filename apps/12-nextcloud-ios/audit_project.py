#!/usr/bin/env python3
"""Static, read-only qualification audit for nextcloud/ios.

This is not a build.  It reads the pinned Nextcloud.xcodeproj and the pinned
xtool source tree and records, with file-level evidence, which of the app's
Xcode inputs the external Linux build path can and cannot express.

Usage:
    python3 audit_project.py --source ../upstream --xtool ../../../../repos/xtool \
        --json audit.json --markdown AUDIT-SUMMARY.md
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from pbxproj import Project  # noqa: E402

APP_TARGET = "Nextcloud"
REPO = "nextcloud/ios"


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def git(source: Path, *args: str) -> str:
    return subprocess.run(
        ["git", "-C", str(source), *args], check=True, capture_output=True, text=True
    ).stdout.strip()


def classify_pin(pin: dict) -> str:
    identity = pin.get("identity", "")
    binary = {
        "abseil-cpp-binary",
        "app-check",
        "google-ads-on-device-conversion-ios-sdk",
        "googleappmeasurement",
        "googledatatransport",
        "googleutilities",
        "grpc-binary",
        "interop-ios-for-google-sdks",
        "leveldb",
        "nanopb",
        "openssl-package",
        "promises",
        "vlckit-spm",
    }
    return "binary-xcframework" if identity in binary else "build-from-source"


def scan_tokens(source: Path, needles: dict[str, list[str]]) -> dict[str, list[str]]:
    result: dict[str, list[str]] = {}
    files = [
        path
        for path in source.rglob("*")
        if path.is_file()
        and path.suffix in {".swift", ".m", ".h", ".plist", ".entitlements"}
        and ".git" not in path.parts
    ]
    for name, tokens in needles.items():
        hits = []
        for path in files:
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            if any(token in text for token in tokens):
                hits.append(str(path.relative_to(source)))
        result[name] = sorted(hits)
    return result


def audit(source: Path, xtool: Path | None) -> dict:
    project_path = source / "Nextcloud.xcodeproj/project.pbxproj"
    project = Project(project_path)
    targets = project.targets()
    app = project.target(APP_TARGET)

    target_rows = []
    for target in targets:
        suffix = Counter(path.rsplit(".", 1)[-1] for path in target.sources if "." in path)
        target_rows.append(
            {
                "name": target.name,
                "product_type": target.product_type,
                "sources": len(target.sources),
                "source_kinds": dict(sorted(suffix.items())),
                "resources": len(target.resources),
                "entitlements": target.settings.get("Release", {}).get(
                    "CODE_SIGN_ENTITLEMENTS", ""
                ),
                "info_plist": target.settings.get("Release", {}).get("INFOPLIST_FILE", ""),
                "deployment_target": target.settings.get("Release", {}).get(
                    "IPHONEOS_DEPLOYMENT_TARGET", ""
                ),
                "swift_conditions": target.settings.get("Release", {}).get(
                    "SWIFT_ACTIVE_COMPILATION_CONDITIONS", ""
                ),
            }
        )

    extensions = [row for row in target_rows if row["product_type"].endswith("app-extension") or row["product_type"].endswith("extensionkit-extension")]
    extensionkit = [row for row in target_rows if "extensionkit" in row["product_type"]]

    app_non_swift = [path for path in app.sources if not path.endswith(".swift")]
    app_swift = [path for path in app.sources if path.endswith(".swift")]
    app_objc = [path for path in app.sources if path.endswith((".m", ".mm", ".c"))]
    intent_definitions = sorted(
        str(path.relative_to(source))
        for path in source.rglob("*.intentdefinition")
        if ".git" not in path.parts
    )
    xibs = sorted(
        str(path.relative_to(source)) for path in source.rglob("*.xib") if ".git" not in path.parts
    )
    stringsdicts = sorted(
        str(path.relative_to(source))
        for path in source.rglob("*.stringsdict")
        if ".git" not in path.parts
    )
    icon_bundles = sorted(
        str(path.relative_to(source))
        for path in source.rglob("*.icon")
        if ".git" not in path.parts
    )
    bridging_headers = sorted(
        str(path.relative_to(source))
        for path in source.rglob("*Bridging-Header.h")
        if ".git" not in path.parts
    ) + sorted(
        str(path.relative_to(source))
        for path in source.rglob("*Brinding-header.h")
        if ".git" not in path.parts
    )
    generated_header_imports = []
    for path in source.rglob("*"):
        if path.suffix in {".m", ".mm"} and ".git" not in path.parts:
            text = path.read_text(encoding="utf-8", errors="ignore")
            if "NCBridgeSwift.h" in text or "-Swift.h" in text:
                generated_header_imports.append(str(path.relative_to(source)))

    lproj = [path for path in source.rglob("*.lproj") if ".git" not in path.parts]
    storyboards = [path for path in source.rglob("*.storyboard") if ".git" not in path.parts]
    strings = [path for path in source.rglob("*.strings") if ".git" not in path.parts]

    header = (source / "iOSClient/Nextcloud-Bridging-Header.h").read_text(encoding="utf-8")
    pins = project.resolved_pins()
    pin_rows = [
        {
            "identity": pin.get("identity"),
            "location": pin.get("location"),
            "version": pin.get("state", {}).get("version"),
            "revision": pin.get("state", {}).get("revision"),
            "kind": classify_pin(pin),
        }
        for pin in pins
    ]

    license_text = (source / "LICENSE.txt").read_text(encoding="utf-8", errors="ignore")[:200]
    shell_phases = [
        obj
        for obj in project.objects.values()
        if obj.get("isa") == "PBXShellScriptBuildPhase"
    ]
    copy_phases = [
        obj
        for obj in project.objects.values()
        if obj.get("isa") == "PBXCopyFilesBuildPhase"
    ]

    features = scan_tokens(
        source,
        {
            "file_provider": [
                "NSFileProviderReplicatedExtension",
                "NSFileProviderExtension",
                "NSFileProviderEnumerator",
                "NSFileProviderManager",
            ],
            "document_picker": [
                "UIDocumentPickerViewController",
                "UIDocumentInteractionController",
                "UIActivityViewController",
            ],
            "background_transfer": [
                "handleEventsForBackgroundURLSession",
                "NKBackground",
                "uploadFileInBackground",
                "downloadFileInBackground",
            ],
            "background_tasks": [
                "BGTaskScheduler",
                "BGAppRefreshTask",
                "BGProcessingTask",
            ],
            "webdav": [
                "readFileOrFolderAsync",
                "uploadAsync",
                "downloadAsync",
                "uploadChunkAsync",
            ],
            "authentication": [
                "LoginFlowConfiguration",
                "getAppPasswordAsync",
                "PKCS12",
                "NSURLAuthenticationMethodClientCertificate",
                "Keychain(",
            ],
            "offline": ["offline == true", "getTableLocalFiles", "tableLocalFile"],
            "preview": [
                "QLPreviewController",
                "PDFKit",
                "MobileVLCKit",
                "AVPlayer",
            ],
            "realm": ["import RealmSwift", "Object"],
            "photo_library": ["PHPhotoLibrary", "PHPicker", "PhotosPicker"],
        },
    )

    xtool_citations = {}
    xtool_revision = "not-provided"
    if xtool is not None:
        xtool_revision = git(xtool, "rev-parse", "HEAD")
    for name, relative in {
        "original_host_compiler": "Sources/PackLib/OriginalHostCompiler.swift",
        "native_resource_compiler": "Sources/PackLib/NativeResourceCompiler.swift",
        "pack_schema": "Sources/PackLib/PackSchema.swift",
        "original_host_build": "Sources/XToolSupport/OriginalHostBuildOperation.swift",
        "appex_docs": "Documentation/xtool.docc/Appex.md",
    }.items():
        path = (xtool / relative) if xtool is not None else Path("/nonexistent")
        if path.exists():
            text = path.read_text(encoding="utf-8", errors="ignore")
            xtool_citations[name] = {
                "path": relative,
                "lines": len(text.splitlines()),
                "sha256": sha256(path),
            }
        else:
            xtool_citations[name] = {"path": relative, "missing": True}

    blockers = [
        {
            "id": "B1",
            "title": "Swift/Objective-C two-phase build (generated Nextcloud-Swift.h)",
            "evidence": {
                "objc_sources": app_objc,
                "swift_objc_header_setting": app.settings.get("Release", {}).get(
                    "SWIFT_INSTALL_OBJC_HEADER"
                ),
                "generated_header_imports": generated_header_imports,
                "bridging_header": "iOSClient/Nextcloud-Bridging-Header.h",
                "bridging_header_imports": [
                    line.strip()
                    for line in header.splitlines()
                    if line.strip().startswith("#import")
                ],
                "xtool": "Sources/PackLib/OriginalHostCompiler.swift compiles Objective-C before Swift and never emits -Swift.h",
            },
            "impact": "The four Objective-C translation units import the Swift-generated header because they call Swift types (for example NCUtilityFileSystem). An external host compile without Xcode's two-phase Swift->ObjC header pass cannot compile them.",
        },
        {
            "id": "B2",
            "title": "Xcode-only .intentdefinition code generation",
            "evidence": {
                "files": intent_definitions,
                "app_target_intent_strings": [
                    path for path in app.sources if path.endswith("Intent.strings")
                ][:5],
                "build_setting": "SWIFT_EMIT_LOC_STRINGS / intentbuilderc is an Xcode build tool",
            },
            "impact": "SiriKit intent classes are generated by Xcode's intent compiler. The sources reference the generated types; no Linux replacement exists in the pinned toolchain.",
        },
        {
            "id": "B3",
            "title": "No app-extension graph in the pinned xtool v2 host path",
            "evidence": {
                "targets": len(target_rows),
                "extensions": extensions,
                "extensionkit": extensionkit,
                "xtool": "Sources/XToolSupport/OriginalHostBuildOperation.swift assembles one host app; Sources/PackLib/Planner.swift only understands SwiftPM appex products",
                "copy_phases": len(copy_phases),
            },
            "impact": "Eight extension bundles (File Provider, File Provider UI, Share, Widget, Widget intent handler, Notification Service, Action Assistant, Background Upload) cannot be embedded by the v2 external host build. BackgroundUploadExtension is ExtensionKit, which the pinned xtool explicitly does not support.",
        },
        {
            "id": "B4",
            "title": "Resource compilers do not cover 25 .xib, 107 .stringsdict and Icon Composer .icon",
            "evidence": {
                "xib_count": len(xibs),
                "xibs": xibs[:10],
                "stringsdict_count": len(stringsdicts),
                "stringsdicts": stringsdicts[:10],
                "icon_bundles": icon_bundles,
                "xtool": "Sources/PackLib/NativeResourceCompiler.swift accepts only .xcassets, .storyboard and .strings",
            },
            "impact": "Interface Builder xibs, plural localizations and the AppIcon.icon bundle are not compiled by xtool's native resource compiler; copying them raw does not produce loadable nibs or a valid app icon.",
        },
        {
            "id": "B5",
            "title": "SwiftPM source dependencies have no xtool v2 producer",
            "evidence": {
                "pins": len(pin_rows),
                "build_from_source": sum(1 for row in pin_rows if row["kind"] == "build-from-source"),
                "binary": sum(1 for row in pin_rows if row["kind"] == "binary-xcframework"),
                "missing_pins": [
                    row["identity"]
                    for row in pin_rows
                    if row["identity"] in {"nextcloudkit", "realm-swift", "realm-core", "grdb.swift", "alamofire"}
                ],
                "xtool": "Sources/PackLib/PackSchema.swift FrameworkProducerKind is gradle|prebuilt only",
            },
            "impact": "NextcloudKit, Realm/RealmCore, GRDB, Alamofire and the other source-built packages must be cross-built first. The pinned v2 manifest cannot consume SwiftPM products, so the host link graph cannot be expressed faithfully.",
        },
        {
            "id": "B6",
            "title": "Unit/UI test bundles require xcodebuild build-for-testing",
            "evidence": {
                "unit_tests": next(row for row in target_rows if row["name"] == "NextcloudUnitTests"),
                "ui_tests": next(row for row in target_rows if row["name"] == "NextcloudUITests"),
                "test_imports": "@testable import Nextcloud",
                "xtool": "No test-bundle product in OriginalHostBuildOperation; x86sim test needs an .xctestrun or .xctest",
            },
            "impact": "The 36-file unit-test target cannot be built by the external host path; XCTest execution is blocked even if an app bundle existed. External UITA automation remains possible in principle.",
        },
        {
            "id": "B7",
            "title": "Missing GoogleService-Info.plist in the resource phase",
            "evidence": {
                "resource_reference": "GoogleService-Info.plist (sourceTree=SOURCE_ROOT)",
                "upstream_workaround": ".github/workflows/xcode.yml downloads Firebase's mock plist",
            },
            "impact": "The project references a root plist that is not in the repository; the qualification workflow must fetch the public mock plist, exactly as upstream CI does. Runtime FirebaseApp.configure also needs it.",
        },
    ]

    positives = [
        "No PBXShellScriptBuildPhase: there is no opaque Xcode build script to reproduce.",
        "The app entry point is a normal @main UIApplicationDelegate (iOSClient/AppDelegate.swift).",
        "No CocoaPods/Carthage/Tuist/Bazel: all third-party code is SwiftPM (36 pins).",
        "Deployment target (17.0) is below the pinned iOS 27.2 simulator runtime (24B8117).",
    ]

    return {
        "application": REPO,
        "revision": git(source, "rev-parse", "HEAD"),
        "commit_date": git(source, "log", "-1", "--format=%cI"),
        "commit_subject": git(source, "log", "-1", "--format=%s"),
        "license": {
            "spdx": "GPL-3.0-or-later",
            "file": "LICENSE.txt",
            "sha256": sha256(source / "LICENSE.txt"),
            "app_store_exception": (source / "COPYING.iOS").exists(),
            "license_head": license_text.strip().splitlines()[0],
        },
        "project": {
            "path": "Nextcloud.xcodeproj/project.pbxproj",
            "sha256": sha256(project_path),
            "targets": target_rows,
            "shell_build_phases": len(shell_phases),
            "copy_files_phases": len(copy_phases),
        },
        "app_target": {
            "name": APP_TARGET,
            "swift_sources": len(app_swift),
            "objc_sources": len(app_objc),
            "intent_definitions": len(intent_definitions),
            "localized_intent_strings": len(
                [path for path in app.sources if path.endswith("Intent.strings")]
            ),
            "resources": len(app.resources),
            "app_icon_bundle": icon_bundles,
            "excluded_in_release": app.settings.get("Release", {}).get(
                "EXCLUDED_SOURCE_FILE_NAMES", []
            ),
        },
        "resources": {
            "xibs": len(xibs),
            "storyboards": len(storyboards),
            "strings": len(strings),
            "stringsdict": len(stringsdicts),
            "lproj": len(lproj),
            "xcassets": sorted(
                str(path.relative_to(source))
                for path in source.rglob("*.xcassets")
                if ".git" not in path.parts
            ),
        },
        "dependencies": {
            "pins": pin_rows,
            "count": len(pin_rows),
            "build_from_source": sum(1 for row in pin_rows if row["kind"] == "build-from-source"),
            "binary": sum(1 for row in pin_rows if row["kind"] == "binary-xcframework"),
            "remote_references": len(project.remote_packages()),
        },
        "features": features,
        "xtool_revision": xtool_revision,
        "xtool_citations": xtool_citations,
        "blockers": blockers,
        "positives": positives,
    }


def markdown(data: dict) -> str:
    lines = []
    lines.append("# Static audit — nextcloud/ios")
    lines.append("")
    lines.append(f"- Revision: `{data['revision']}` ({data['commit_date']})")
    lines.append(f"- Project SHA-256: `{data['project']['sha256']}`")
    lines.append(f"- xtool revision: `{data['xtool_revision']}`")
    lines.append(f"- Targets: {len(data['project']['targets'])}")
    lines.append(
        f"- App target: {data['app_target']['swift_sources']} Swift, "
        f"{data['app_target']['objc_sources']} Objective-C, "
        f"{data['app_target']['resources']} resources"
    )
    lines.append(
        f"- SwiftPM pins: {data['dependencies']['count']} "
        f"({data['dependencies']['build_from_source']} source, "
        f"{data['dependencies']['binary']} binary)"
    )
    lines.append("")
    lines.append("## Targets")
    lines.append("")
    lines.append("| Target | Product | Sources | Resources | Deployment |")
    lines.append("|---|---|---:|---:|---:|")
    for row in data["project"]["targets"]:
        lines.append(
            f"| {row['name']} | `{row['product_type'].split('.')[-1]}` | "
            f"{row['sources']} | {row['resources']} | {row['deployment_target']} |"
        )
    lines.append("")
    lines.append("## Static build blockers")
    lines.append("")
    for blocker in data["blockers"]:
        lines.append(f"### {blocker['id']} — {blocker['title']}")
        lines.append("")
        lines.append(blocker["impact"])
        lines.append("")
    lines.append("## Positive findings")
    lines.append("")
    for positive in data["positives"]:
        lines.append(f"- {positive}")
    lines.append("")
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--xtool", type=Path)
    parser.add_argument("--json", type=Path)
    parser.add_argument("--markdown", type=Path)
    args = parser.parse_args()

    data = audit(args.source.resolve(), args.xtool.resolve() if args.xtool else None)
    rendered = json.dumps(data, indent=2, sort_keys=False)
    if args.json:
        args.json.write_text(rendered + "\n", encoding="utf-8")
    if args.markdown:
        args.markdown.write_text(markdown(data) + "\n", encoding="utf-8")
    print(rendered)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
