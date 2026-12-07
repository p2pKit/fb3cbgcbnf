#!/usr/bin/env python3
"""Read-only static inventory of the Wikipedia iOS application.

Usage: python3 inventory.py <app-checkout> <output.json>

Nothing is written inside the application checkout. The script only reads files
and emits a machine-readable summary used by the qualification REPORT.md and the
GitHub Actions job summary.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path

SKIP_DIRS = {".git", ".build", "DerivedData", "node_modules"}


def walk(root: Path):
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in filenames:
            yield Path(dirpath) / name


def walk_dirs(root: Path):
    """Bundle directories such as .xcassets / .xcdatamodeld / .icon."""
    for dirpath, dirnames, _ in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for name in list(dirnames):
            path = Path(dirpath) / name
            if path.suffix.lower() in {".xcassets", ".xcdatamodeld", ".xcdatamodel",
                                       ".xcmappingmodel", ".icon", ".stickerpack",
                                       ".stickersiconset", ".bundle"}:
                yield path
                dirnames.remove(name)


def count_suffix(files, *suffixes):
    return sum(1 for p in files if p.suffix.lower() in suffixes)


def loc(files, *suffixes):
    total = 0
    for p in files:
        if p.suffix.lower() not in suffixes:
            continue
        try:
            with p.open("rb") as handle:
                total += handle.read().count(b"\n")
        except OSError:
            pass
    return total


def read(path: Path, limit: int | None = None) -> str:
    try:
        with path.open("r", encoding="utf-8", errors="replace") as handle:
            return handle.read(limit) if limit else handle.read()
    except OSError:
        return ""


def git(root: Path, *args: str) -> str:
    try:
        return subprocess.run(
            ["git", "-C", str(root), *args],
            capture_output=True, text=True, check=False, timeout=60,
        ).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def parse_pbxproj(text: str):
    """Targets, shell build phases and their owning targets."""
    shell_phases = {}
    for match in re.finditer(
        r"(\w{24}) /\* ([^*]+) \*/ = \{\n\t\t\tisa = PBXShellScriptBuildPhase;(.*?)\n\t\t\};",
        text,
        re.S,
    ):
        script = re.search(r'shellScript = "(.*?)";\n', match.group(3), re.S)
        raw = script.group(1) if script else ""
        shell_phases[match.group(1)] = {
            "name": match.group(2),
            "script": raw.replace("\\n", "\n").strip(),
        }

    targets = []
    for match in re.finditer(
        r"(\w{24}) /\* ([^*]+) \*/ = \{\n\t\t\tisa = PBXNativeTarget;(.*?)\n\t\t\};",
        text,
        re.S,
    ):
        name, body = match.group(2), match.group(3)
        product_type = re.search(r'productType = "([^"]+)"', body)
        phases = re.search(r"buildPhases = \((.*?)\);", body, re.S)
        ids = re.findall(r"(\w{24}) /\*", phases.group(1)) if phases else []
        scripts = [shell_phases[i] for i in ids if i in shell_phases]
        targets.append(
            {
                "name": name,
                "product_type": product_type.group(1) if product_type else None,
                "shell_script_phases": scripts,
            }
        )
    return targets


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__)
        return 2

    app = Path(sys.argv[1]).resolve()
    out = Path(sys.argv[2]).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)

    files = list(walk(app))
    dirs = list(walk_dirs(app))
    rel = lambda p: str(p.relative_to(app))

    project = app / "Wikipedia.xcodeproj" / "project.pbxproj"
    project_text = read(project)
    targets = parse_pbxproj(project_text)

    packages = sorted(rel(p) for p in files if p.name == "Package.swift")
    resolved = app / "Wikipedia.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
    dependencies = []
    if resolved.exists():
        data = json.loads(read(resolved))
        for pin in data.get("pins", []):
            state = pin.get("state", {})
            dependencies.append(
                {
                    "identity": pin.get("identity"),
                    "location": pin.get("location"),
                    "version": state.get("version"),
                    "branch": state.get("branch"),
                    "revision": state.get("revision"),
                }
            )

    def json_len(path: Path):
        try:
            value = json.loads(read(path))
            return len(value) if isinstance(value, list) else None
        except (json.JSONDecodeError, OSError):
            return None

    # Language catalogues.
    language_catalog = app / "Wikipedia/Code/wikipedia-languages.json"
    variant_catalog = app / "Wikipedia/Code/wikipedia-language-variants.json"
    native_localizations = app / "WMFLocalizations/Sources/WMFNativeLocalizations/Resources"

    deployment_targets = sorted(set(re.findall(r"IPHONEOS_DEPLOYMENT_TARGET = ([0-9.]+)", project_text)))
    swift_versions = sorted(set(re.findall(r"SWIFT_VERSION = ([0-9.]+)", project_text)))
    sdkroots = sorted(set(re.findall(r"SDKROOT = ([a-z]+)", project_text)))

    entitlements = {}
    for path in sorted(app.rglob("*.entitlements")):
        keys = re.findall(r"<key>([^<]+)</key>", read(path))
        entitlements[rel(path)] = keys

    core_data_models = sorted(rel(p) for p in dirs if p.suffix == ".xcdatamodeld")
    storyboards = sorted(rel(p) for p in files if p.suffix == ".storyboard")
    xibs = sorted(rel(p) for p in files if p.suffix == ".xib")
    asset_catalogs = sorted(rel(p) for p in dirs if p.suffix == ".xcassets")
    icon_composer = sorted(rel(p) for p in dirs if p.suffix == ".icon")
    stringsdict = [rel(p) for p in files if p.suffix == ".stringsdict"]
    sticker_packs = sorted(rel(p) for p in dirs if p.suffix == ".stickerpack")

    bridging_headers = sorted(rel(p) for p in files if "Bridging-Header" in p.name)

    # Interop / framework evidence.
    wmf_imports = 0
    objc_files = [p for p in files if p.suffix in (".m", ".h")]
    for path in objc_files:
        if path.suffix == ".h":
            continue
        if re.search(r"#import <WMF/", read(path, 65536)):
            wmf_imports += 1

    webkit_files = [rel(p) for p in files if p.suffix in (".swift", ".m", ".h")
                    and re.search(r"\bWKWebView\b|\bWKURLSchemeHandler\b", read(p, 262144))]
    pcs_files = [rel(p) for p in files if p.suffix in (".swift", ".m")
                 and re.search(r"\bPCS\b|mobile-html|page/mobile-html", read(p, 262144))]
    accessibility_files = [rel(p) for p in files if p.suffix in (".swift", ".m")
                           and re.search(r"UIAccessibility|accessibilityLabel|accessibilityIdentifier",
                                         read(p, 262144))]
    dynamic_type_files = [rel(p) for p in files if p.suffix in (".swift", ".m")
                          and re.search(r"UIFontMetrics|preferredFont|adjustsFontForContentSizeCategory",
                                        read(p, 262144))]

    rtl_markers = {
        "rtl_scheme": (app / "Wikipedia.xcodeproj/xcshareddata/xcschemes/RTL.xcscheme").exists(),
        "scheme_launch_locale_he": "he_IL" in read(
            app / "Wikipedia.xcodeproj/xcshareddata/xcschemes/RTL.xcscheme"
        ),
        "arabic_localization": (native_localizations / "ar.lproj").is_dir(),
        "hebrew_localization": (native_localizations / "he.lproj").is_dir(),
        "persian_localization": (native_localizations / "fa.lproj").is_dir(),
        "urdu_localization": (native_localizations / "ur.lproj").is_dir(),
        "yiddish_localization": (native_localizations / "yi.lproj").is_dir(),
    }

    themes = sorted(set(re.findall(r"case (default|sepia|dark|black)\b", read(app / "WMF Framework/Theme.swift"))))

    # Build phases that call a repository script which needs macOS host tooling.
    macos_phase_findings = []
    for target in targets:
        for phase in target["shell_script_phases"]:
            script_text = phase["script"]
            referenced_swift = sorted(set(re.findall(r"[\w./$\{\}-]*\.sh\b", script_text)))
            for candidate in referenced_swift:
                cleaned = candidate.replace("$SRCROOT/", "").replace("${SRCROOT}/", "")
                if "SRCROOT" in cleaned:
                    cleaned = cleaned.split("/", 1)[-1]
                script_path = app / cleaned
                if not script_path.is_file():
                    continue
                body = read(script_path)
                invocations = sorted(set(re.findall(r"xcrun[^\n]*", body)))
                if invocations:
                    macos_phase_findings.append(
                        {
                            "target": target["name"],
                            "phase": phase["name"],
                            "repository_script": cleaned,
                            "macos_tool_invocations": invocations[:6],
                        }
                    )
            inline = sorted(set(re.findall(r"(?:/usr/bin/)?(?:xcrun|xcodebuild|hdiutil|codesign|actool|ibtool)[^\n]*",
                                           script_text)))
            if inline and not any(f["target"] == target["name"] and f["phase"] == phase["name"]
                                  for f in macos_phase_findings):
                macos_phase_findings.append(
                    {
                        "target": target["name"],
                        "phase": phase["name"],
                        "repository_script": None,
                        "macos_tool_invocations": inline[:6],
                    }
                )

    test_plans = {}
    for path in sorted((app / "Test Plans").glob("*.xctestplan")):
        try:
            plan = json.loads(read(path))
            test_plans[rel(path)] = [c.get("name") for c in plan.get("configurations", [])]
        except json.JSONDecodeError:
            test_plans[rel(path)] = None

    launch_arguments = sorted(set(re.findall(r'"(-WMF[A-Za-z0-9]+)"', "\n".join(
        read(p, 262144) for p in files if p.suffix == ".swift"
    ))))

    data = {
        "application": "Wikipedia for iOS",
        "upstream": "https://github.com/wikimedia/wikipedia-ios",
        "license": "MIT",
        "license_file": "LICENSE.txt",
        "commit_sha": git(app, "rev-parse", "HEAD"),
        "commit_date": git(app, "show", "-s", "--format=%cI", "HEAD"),
        "commit_subject": git(app, "show", "-s", "--format=%s", "HEAD"),
        "branch_hint": git(app, "rev-parse", "--abbrev-ref", "HEAD"),
        "submodules": read(app / ".gitmodules").strip(),
        "counts": {
            "tracked_files_in_checkout": len([p for p in files if ".git" not in p.parts]),
            "swift_files": count_suffix(files, ".swift"),
            "objc_implementation_files": count_suffix(files, ".m"),
            "objc_header_files": count_suffix(files, ".h"),
            "swift_loc": loc(files, ".swift"),
            "objc_loc": loc(files, ".m", ".h"),
            "storyboards": len(storyboards),
            "xibs": len(xibs),
            "asset_catalogs": len(asset_catalogs),
            "core_data_models": len(core_data_models),
            "strings_files": count_suffix(files, ".strings"),
            "stringsdict_files": len(stringsdict),
            "entitlements_files": len(entitlements),
            "icon_composer_bundles": len(icon_composer),
        },
        "xcode_project": {
            "path": "Wikipedia.xcodeproj",
            "pbxproj_lines": project_text.count("\n") + 1,
            "targets": [
                {
                    "name": t["name"],
                    "product_type": t["product_type"],
                    "shell_script_phases": [s["name"] for s in t["shell_script_phases"]],
                }
                for t in targets
            ],
            "shell_script_phases": [
                {
                    "target": t["name"],
                    "name": s["name"],
                    "script": s["script"][:400],
                }
                for t in targets
                for s in t["shell_script_phases"]
            ],
            "deployment_targets": deployment_targets,
            "swift_versions": swift_versions,
            "sdkroots": sdkroots,
            "schemes": sorted(
                p.stem
                for p in (app / "Wikipedia.xcodeproj/xcshareddata/xcschemes").glob("*.xcscheme")
            ),
        },
        "swift_packages": {
            "package_manifests": packages,
            "resolved_dependencies": dependencies,
            "binary_dependency_risk": [
                d["identity"] for d in dependencies
                if d["identity"] in {"rive-ios", "hcaptcha-ios-sdk"}
            ],
        },
        "interop": {
            "bridging_headers": bridging_headers,
            "bridging_header_lines": {
                h: read(app / h).count("\n") + 1 for h in bridging_headers
            },
            "objc_sources_importing_modular_wmf": wmf_imports,
            "modular_framework_target": "WMF",
            "umbrella_header": next(
                (rel(p) for p in files if p.name == "WMF.h"), None
            ),
            "objc_sources": count_suffix(files, ".m"),
        },
        "rendering": {
            "webkit_touching_files": len(webkit_files),
            "webkit_examples": webkit_files[:12],
            "page_content_service_files": len(pcs_files),
            "page_content_service_examples": pcs_files[:12],
            "url_scheme_handlers": sorted(
                rel(p) for p in files if p.suffix == ".swift"
                and "WKURLSchemeHandler" in read(p, 262144)
            ),
        },
        "localization": {
            "app_localization_bundles": len(list((app / "Wikipedia/Localizations").glob("*.lproj"))),
            "native_localization_bundles": len(list(native_localizations.glob("*.lproj"))),
            "wikipedia_languages": json_len(language_catalog),
            "language_variants_raw_entries": read(variant_catalog).count('"languageVariantCode"'),
            "app_strings_files": count_suffix(files, ".strings"),
            "stringsdict_files": len(stringsdict),
            **rtl_markers,
        },
        "persistence": {
            "core_data_models": core_data_models,
            "core_data_mapping_models": sorted(rel(p) for p in dirs if p.suffix == ".xcmappingmodel"),
            "coredata_importing_swift_files": sum(
                1 for p in files if p.suffix == ".swift" and "import CoreData" in read(p, 262144)
            ),
            "sqllite_direct_use": sorted(
                rel(p) for p in files if p.suffix == ".swift" and re.search(r"\bSQLite3?\b|sqlite3_", read(p, 262144))
            ),
            "url_cache_subclasses": sorted(
                rel(p) for p in files if p.suffix == ".swift" and "URLCache" in read(p, 262144)
            ),
        },
        "ui": {
            "storyboard_paths": storyboards,
            "xib_paths": xibs,
            "asset_catalog_paths": asset_catalogs,
            "icon_composer_bundles": icon_composer,
            "sticker_packs": sticker_packs,
            "themes": themes,
            "accessibility_touching_files": len(accessibility_files),
            "dynamic_type_touching_files": len(dynamic_type_files),
            "swiftui_importing_files": sum(
                1 for p in files if p.suffix == ".swift" and "import SwiftUI" in read(p, 262144)
            ),
            "uikit_importing_files": sum(
                1 for p in files if p.suffix == ".swift" and "import UIKit" in read(p, 262144)
            ),
        },
        "tests": {
            "test_plans": test_plans,
            "unit_test_source_files": sum(
                1 for p in files if p.suffix in (".swift", ".m") and "WikipediaUnitTests" in p.parts
            ),
            "ui_test_source_files": sum(
                1 for p in files if p.suffix == ".swift" and "WikipediaUITests" in p.parts
            ),
            "launch_arguments": launch_arguments,
        },
        "distribution": {
            "entitlements": entitlements,
            "app_extensions": sorted(
                t["name"] for t in targets
                if (t["product_type"] or "").startswith("com.apple.product-type.app-extension")
            ),
            "test_bundles": sorted(
                t["name"] for t in targets
                if "bundle" in (t["product_type"] or "")
            ),
            "command_line_targets": sorted(
                t["name"] for t in targets
                if (t["product_type"] or "").endswith("product-type.tool")
            ),
        },
        "build_host_requirements": {
            "macos_only_build_phase_scripts": macos_phase_findings,
            "build_phase_scripts_total": sum(len(t["shell_script_phases"]) for t in targets),
            "requires_xcodebuild": True,
            "requires_macos_host_tool_build": True,
        },
    }

    out.write_text(json.dumps(data, indent=2, sort_keys=False) + "\n")
    print(json.dumps({k: data[k] for k in ("commit_sha", "counts")}, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
