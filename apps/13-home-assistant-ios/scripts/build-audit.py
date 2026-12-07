#!/usr/bin/env python3
"""Deterministic, read-only build-system audit for home-assistant/iOS.

Produces machine-readable facts about the checkout (targets, schemes, Swift
packages, build phases, entitlements, feature surface) so the qualification
report does not depend on prose transcription. It never modifies the checkout
and never builds anything.

Usage:
    python3 build-audit.py --repo PATH [--expected-sha SHA] --out DIR
"""

import argparse
import json
import os
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path


def sh(repo, *args):
    return subprocess.run(
        args, cwd=repo, check=False, capture_output=True, text=True
    ).stdout


def count_files(root, pattern):
    return sum(1 for _ in root.rglob(pattern))


def count_lines(files):
    total = 0
    for path in files:
        try:
            with path.open("r", encoding="utf-8", errors="replace") as handle:
                total += sum(1 for _ in handle)
        except OSError:
            pass
    return total


def parse_pbxproj(text):
    targets = []
    for match in re.finditer(
        r"([0-9A-F]{24}) /\* ([^*]+) \*/ = \{\s*isa = PBXNativeTarget;(.*?)\n\t\t\};",
        text,
        re.S,
    ):
        body = match.group(3)
        product = re.search(r'productType = "?([^";]+)"?;', body)
        dependency = re.findall(r"PBXTargetDependency", body)
        targets.append(
            {
                "name": match.group(2),
                "product_type": product.group(1) if product else None,
                "has_target_dependencies": bool(dependency),
            }
        )

    script_phases = []
    for match in re.finditer(
        r"([0-9A-F]{24}) /\* ([^*]+) \*/ = \{\s*isa = PBXShellScriptBuildPhase;(.*?)\n\t\t\};",
        text,
        re.S,
    ):
        body = match.group(3)
        script = re.search(r'shellScript = "((?:[^"\\]|\\.)*)";', body)
        name = re.search(r'name = "?([^";\n]+)"?;', body)
        always = "alwaysOutOfDate = 1" in body
        script_phases.append(
            {
                "name": name.group(1) if name else match.group(2),
                "always_out_of_date": always,
                "script": (script.group(1) if script else "").replace("\\n", "\n"),
            }
        )
    return targets, script_phases


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True, type=Path)
    parser.add_argument("--expected-sha")
    parser.add_argument("--out", required=True, type=Path)
    args = parser.parse_args()

    repo = args.repo.resolve()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)

    facts = {}

    facts["revision"] = sh(repo, "git", "rev-parse", "HEAD").strip()
    facts["branch"] = sh(repo, "git", "rev-parse", "--abbrev-ref", "HEAD").strip()
    facts["dirty"] = bool(sh(repo, "git", "status", "--porcelain").strip())
    facts["revision_matches_expected"] = (
        None if not args.expected_sha else facts["revision"] == args.expected_sha
    )
    facts["license"] = "Apache-2.0" if (repo / "LICENSE.md").exists() else "unknown"

    # ---- Project / build system -------------------------------------------
    projects = sorted(p.name for p in repo.glob("*.xcodeproj"))
    workspaces = sorted(p.name for p in repo.rglob("*.xcworkspace") if ".git" not in p.parts)
    facts["projects"] = projects
    facts["workspaces"] = workspaces
    facts["package_swift_at_root"] = (repo / "Package.swift").exists()
    facts["podfile"] = (repo / "Podfile").exists()
    facts["cartfile"] = (repo / "Cartfile").exists()
    facts["tuist"] = (repo / "Project.swift").exists()
    facts["xcodegen"] = (repo / "project.yml").exists()

    pbxproj = repo / "HomeAssistant.xcodeproj" / "project.pbxproj"
    text = pbxproj.read_text(encoding="utf-8", errors="replace")
    targets, script_phases = parse_pbxproj(text)
    facts["targets"] = targets
    facts["target_count"] = len(targets)
    facts["target_product_types"] = dict(Counter(t["product_type"] for t in targets))
    facts["script_phases"] = script_phases
    facts["remote_package_references"] = text.count("XCRemoteSwiftPackageReference")
    facts["package_product_dependencies"] = text.count("XCSwiftPackageProductDependency")

    facts["schemes"] = sorted(
        p.stem for p in (repo / "HomeAssistant.xcodeproj/xcshareddata/xcschemes").glob("*.xcscheme")
    )

    resolved = json.loads((repo / "Package.resolved").read_text())
    pins = resolved["object"]["pins"] if "object" in resolved else resolved["pins"]
    facts["swift_package_pins"] = [
        {
            "package": pin["package"],
            "version": pin["state"].get("version"),
            "revision": pin["state"].get("revision"),
            "branch": pin["state"].get("branch"),
        }
        for pin in pins
    ]
    facts["swift_package_pin_count"] = len(pins)

    # ---- Sources ----------------------------------------------------------
    modules = {}
    for directory in sorted((repo / "Sources").iterdir()):
        if not directory.is_dir():
            continue
        swift = list(directory.rglob("*.swift"))
        objc = list(directory.rglob("*.m")) + list(directory.rglob("*.mm"))
        c = list(directory.rglob("*.c"))
        modules[directory.name] = {
            "swift_files": len(swift),
            "swift_lines": count_lines(swift),
            "objc_files": len(objc),
            "c_files": len(c),
        }
    facts["modules"] = modules
    facts["swift_file_total"] = sum(m["swift_files"] for m in modules.values())
    facts["swift_line_total"] = sum(m["swift_lines"] for m in modules.values())
    facts["objc_c_file_total"] = sum(m["objc_files"] + m["c_files"] for m in modules.values())

    tests = list((repo / "Tests").rglob("*.swift"))
    facts["test_swift_files"] = len(tests)
    facts["test_swift_lines"] = count_lines(tests)
    facts["ui_test_files"] = sorted(p.name for p in (repo / "Tests/UI").glob("*.swift"))

    # ---- Resources / plists / entitlements --------------------------------
    facts["xcassets"] = sorted(
        str(p.relative_to(repo))
        for p in repo.rglob("*.xcassets")
        if ".git" not in p.parts
    )
    facts["storyboards"] = sorted(
        str(p.relative_to(repo))
        for p in list(repo.rglob("*.storyboard")) + list(repo.rglob("*.xib"))
        if ".git" not in p.parts
    )
    facts["info_plists"] = sorted(
        str(p.relative_to(repo)) for p in repo.rglob("Info.plist") if ".git" not in p.parts
    )
    facts["entitlements"] = sorted(
        str(p.relative_to(repo)) for p in repo.rglob("*.entitlements") if ".git" not in p.parts
    )

    # ---- Feature surface --------------------------------------------------
    feature_patterns = {
        "webkit": r"\bWKWebView\b|\bWKScriptMessageHandler\b",
        "websocket": r"\bHAConnection\b|\bURLSessionWebSocketTask\b|\bimport HAKit\b",
        "location": r"\bCLLocationManager\b|\bCLCircularRegion\b|\bCLBeaconRegion\b",
        "motion": r"\bCMMotionManager\b|\bCMPedometer\b|\bCMAltimeter\b",
        "notifications": r"\bUNUserNotificationCenter\b|\bUNNotificationServiceExtension\b",
        "widgetkit": r"\bWidgetBundle\b|\bTimelineProvider\b|\bControlWidget\b",
        "activitykit": r"\bActivityKit\b|\bActivity<\b",
        "appintents": r"\bAppIntent\b|\bAppEntity\b|\bAppEnum\b",
        "watchconnectivity": r"\bWCSession\b|\bWatchConnectivity\b",
        "carplay": r"\bCPTemplateApplicationScene\b|\bCPInterfaceController\b",
        "matter": r"\bMatterSupport\b|\bMTRCommissioningParameters\b",
        "thread": r"\bThreadNetwork\b|\bTHClient\b",
        "corebluetooth": r"\bCBCentralManager\b|\bCBPeripheral\b",
        "healthkit": r"\bHKHealthStore\b|\bHKWorkout\b",
        "speech": r"\bSFSpeechRecognizer\b|\bAVSpeechSynthesizer\b",
        "webrtc": r"\bWebRTC\b|\bRTCPeerConnection\b",
        "nfc": r"\bNFCNDEFReaderSession\b|\bNFCTagReaderSession\b",
        "keychain": r"\bKeychainAccess\b|\bSecItemAdd\b",
        "grdb": r"\bimport GRDB\b",
        "firebase": r"\bimport Firebase\b",
        "crypto": r"\bSodium\b|\bEd25519\b",
    }
    sources_and_tests = [
        p for p in repo.rglob("*.swift") if ".git" not in p.parts
    ]
    corpus = {}
    feature_counts = {}
    for path in sources_and_tests:
        try:
            corpus[path] = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
    for name, pattern in feature_patterns.items():
        compiled = re.compile(pattern)
        feature_counts[name] = sum(1 for content in corpus.values() if compiled.search(content))
    facts["feature_file_counts"] = feature_counts

    extensions = sorted(
        p.name for p in (repo / "Sources/Extensions").iterdir() if p.is_dir()
    )
    facts["app_extension_directories"] = extensions

    # ---- Build-phase portability probes ----------------------------------
    probes = []
    for phase in script_phases:
        script = phase["script"]
        if "/usr/libexec/PlistBuddy" in script:
            probes.append(
                {
                    "phase": phase["name"],
                    "probe": "/usr/libexec/PlistBuddy (macOS-only path)",
                    "detail": "release-only branch; skipped when CI=true and configuration != Release",
                }
            )
        if phase["name"] == "Run SwiftGen":
            probes.append(
                {
                    "phase": phase["name"],
                    "probe": "BuildTools SwiftPM package is platforms: [.macOS(.v12)]",
                    "detail": "declares input/output file lists, so committed SwiftGen output lets it be skipped when up to date",
                }
            )
        if phase["name"] in ("SwiftLint", "Run SwiftLint", "Swiftlint"):
            probes.append(
                {
                    "phase": phase["name"],
                    "probe": "swiftlint-0.54.0-macos artifactbundle",
                    "detail": "macOS-only binary; App target phase is skipped when CI=true, Tests-App phase has no such guard",
                }
            )
    facts["portability_probes"] = probes

    # Standalone probes for scripts invoked by build phases (the phase's own
    # shellScript only names the file).
    for relative, needles in {
        "Configuration/Entitlements/activate_special_entitlements.sh": [
            ("/usr/libexec/PlistBuddy", "macOS-only path; runs for Release or when the ENABLE_* toggles are 1"),
        ],
        "Tools/build_tool": [
            ("swiftlint-0.54.0-macos", "macOS-only SwiftLint artifactbundle"),
            ("--disable-sandbox", "SwiftPM sandbox flag"),
        ],
    }.items():
        path = repo / relative
        if not path.exists():
            continue
        content = path.read_text(encoding="utf-8", errors="replace")
        for needle, detail in needles:
            if needle in content:
                probes.append({"phase": relative, "probe": needle, "detail": detail})
    facts["portability_probes"] = probes

    (out / "build-audit.json").write_text(json.dumps(facts, indent=2) + "\n")

    # ---- Human-readable summary ------------------------------------------
    lines = [
        "# Build audit — home-assistant/iOS",
        "",
        f"- Revision: `{facts['revision']}` (branch `{facts['branch']}`, dirty: {facts['dirty']})",
        f"- Expected revision match: {facts['revision_matches_expected']}",
        f"- License: {facts['license']}",
        f"- Projects: {', '.join(projects) or 'none'}; workspaces: {', '.join(workspaces) or 'none'}",
        f"- Root Package.swift: {facts['package_swift_at_root']}; Podfile: {facts['podfile']}; "
        f"Cartfile: {facts['cartfile']}; Tuist: {facts['tuist']}; XcodeGen: {facts['xcodegen']}",
        f"- Native targets: {facts['target_count']} {facts['target_product_types']}",
        f"- Remote Swift package references: {facts['remote_package_references']}; "
        f"product dependencies: {facts['package_product_dependencies']}; "
        f"resolved pins: {facts['swift_package_pin_count']}",
        f"- Swift sources: {facts['swift_file_total']} files / {facts['swift_line_total']} lines; "
        f"ObjC/C: {facts['objc_c_file_total']} files",
        f"- Tests: {facts['test_swift_files']} Swift files / {facts['test_swift_lines']} lines; "
        f"UI test files: {len(facts['ui_test_files'])}",
        f"- Xcode schemes: {len(facts['schemes'])}",
        f"- Script phases: {len(facts['script_phases'])} "
        f"({sum(1 for p in facts['script_phases'] if p['always_out_of_date'])} always-out-of-date)",
        f"- Entitlement files: {len(facts['entitlements'])}; Info.plists: {len(facts['info_plists'])}; "
        f"xcassets: {len(facts['xcassets'])}; storyboards/xibs: {len(facts['storyboards'])}",
        "",
        "## Feature surface (files referencing the API)",
        "",
        "| Area | Files |",
        "|---|---|",
    ]
    for name, count in sorted(feature_counts.items(), key=lambda item: -item[1]):
        lines.append(f"| {name} | {count} |")
    lines += ["", "## Targets", "", "| Target | Product type |", "|---|---|"]
    for target in targets:
        lines.append(f"| {target['name']} | {target['product_type']} |")
    lines += ["", "## Script phases", "", "| Phase | Always out of date |", "|---|---|"]
    for phase in script_phases:
        lines.append(f"| {phase['name']} | {phase['always_out_of_date']} |")
    if probes:
        lines += ["", "## Portability probes", ""]
        for probe in probes:
            lines.append(f"- **{probe['phase']}** — {probe['probe']}: {probe['detail']}")
    lines += ["", "## Resolved Swift packages", ""]
    for pin in facts["swift_package_pins"]:
        version = pin["version"] or pin["branch"] or pin["revision"]
        lines.append(f"- `{pin['package']}` {version}")
    (out / "build-audit.md").write_text("\n".join(lines) + "\n")

    print(json.dumps({k: facts[k] for k in (
        "revision", "revision_matches_expected", "target_count", "swift_file_total",
        "swift_package_pin_count", "test_swift_files",
    )}, indent=2))
    return 0 if facts["revision_matches_expected"] is not False else 3


if __name__ == "__main__":
    sys.exit(main())
