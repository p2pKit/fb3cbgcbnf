#!/usr/bin/env bash
# Minimal, independent reproducer for the pinned toolchain's SwiftPM resource
# pipeline on Linux. Four tiny packages, each adding exactly one Xcode-only
# resource kind, so the boundary is attributable to a single feature.
#
# Usage: swb-resource-probe.sh <work-dir> <evidence-dir>
#
# Nothing here comes from the application; it is a platform probe.
set -uo pipefail

work=$1
evidence=$2
mkdir -p "$work" "$evidence"

result="$evidence/swb-resource-probe.txt"
: > "$result"

probe() {
  local name=$1; shift
  local dir="$work/probe-$name"
  rm -rf "$dir"
  mkdir -p "$dir/Sources/Probe"
  cat > "$dir/Package.swift" <<'SWIFT'
// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "Probe",
    defaultLocalization: "en",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Probe", targets: ["Probe"])],
    targets: [
        .target(
            name: "Probe",
            path: "Sources/Probe",
            resources: RESOURCES
        )
    ],
    swiftLanguageModes: [.v5]
)
SWIFT
  cat > "$dir/Sources/Probe/Probe.swift" <<'SWIFT'
import SwiftUI

@main
struct ProbeApp: App {
    var body: some Scene { WindowGroup { Text("probe") } }
}
SWIFT
  case $name in
    plain) sed -i 's/RESOURCES/[]/' "$dir/Package.swift" ;;
    strings)
      sed -i 's/RESOURCES/[.process("Resources")]/' "$dir/Package.swift"
      mkdir -p "$dir/Sources/Probe/Resources/en.lproj"
      printf '"probe" = "probe";\n' > "$dir/Sources/Probe/Resources/en.lproj/Localizable.strings"
      ;;
    assets)
      sed -i 's/RESOURCES/[.process("Resources")]/' "$dir/Package.swift"
      mkdir -p "$dir/Sources/Probe/Resources/Assets.xcassets/Probe.imageset"
      printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==' \
        | base64 -d > "$dir/Sources/Probe/Resources/Assets.xcassets/Probe.imageset/probe.png"
      cat > "$dir/Sources/Probe/Resources/Assets.xcassets/Probe.imageset/Contents.json" <<'JSON'
{
  "images" : [
    { "filename" : "probe.png", "idiom" : "universal", "scale" : "1x" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
      printf '{"info":{"author":"xcode","version":1}}\n' \
        > "$dir/Sources/Probe/Resources/Assets.xcassets/Contents.json"
      ;;
    xib)
      sed -i 's/RESOURCES/[.process("Resources")]/' "$dir/Package.swift"
      mkdir -p "$dir/Sources/Probe/Resources"
      cat > "$dir/Sources/Probe/Resources/Probe.xib" <<'XIB'
<?xml version="1.0" encoding="UTF-8"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.XIB" version="3.0" toolsVersion="22505" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES">
    <dependencies>
        <deployment identifier="iOS"/>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="22504"/>
    </dependencies>
    <objects>
        <placeholder placeholderIdentifier="IBFilesOwner" id="-1" userLabel="File's Owner"/>
        <view contentMode="scaleToFill" id="1">
            <rect key="frame" x="0.0" y="0.0" width="320" height="480"/>
            <autoresizingMask key="autoresizingMask"/>
        </view>
    </objects>
</document>
XIB
      ;;
    coredata)
      sed -i 's/RESOURCES/[.process("Resources")]/' "$dir/Package.swift"
      mkdir -p "$dir/Sources/Probe/Resources/Probe.xcdatamodeld/Probe.xcdatamodel"
      cat > "$dir/Sources/Probe/Resources/Probe.xcdatamodeld/.xccurrentversion" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>_XCCurrentVersionName</key>
	<string>Probe.xcdatamodel</string>
</dict>
</plist>
PLIST
      cat > "$dir/Sources/Probe/Resources/Probe.xcdatamodeld/Probe.xcdatamodel/contents" <<'XML'
<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<model type="com.apple.IDECoreDataModeler.DataModel" documentVersion="1.0" lastSavedToolsVersion="22505" systemVersion="24B91" minimumToolsVersion="Automatic" sourceLanguage="Swift" userDefinedModelVersionIdentifier="">
    <entity name="Item" representedClassName="Item" syncable="YES" codeGenerationType="class">
        <attribute name="name" optional="YES" attributeType="String"/>
    </entity>
</model>
XML
      ;;
    *) echo "unknown probe $name" >&2; return 2 ;;
  esac

  local start end rc
  start=$(date +%s)
  ( cd "$dir" && timeout --signal=TERM --kill-after=30 420 \
      xtool dev build --configuration debug --triple arm64-apple-ios-simulator ) \
    > "$evidence/swb-probe-$name.log" 2>&1
  rc=$?
  end=$(date +%s)
  printf '%s exit=%s seconds=%s\n' "$name" "$rc" "$((end - start))" | tee -a "$result"
  if (( rc != 0 )); then
    grep -m2 -E "not an executable file|error: Build failed|fatal error" "$evidence/swb-probe-$name.log" \
      | cut -c1-220 | sed 's/^/    /' | tee -a "$result" >&2
    # Characterise the staged host tool so the failure is attributable.
    staged="$dir/xtool/.xtool-tmp"
    if [[ -d "$staged" ]]; then
      {
        echo "    staged host tools in $staged:"
        ls -la "$staged" | head -12 | sed 's/^/      /'
        for f in "$staged"/*; do
          [[ -e "$f" || -L "$f" ]] || continue
          printf '      %s -> %s\n' "$(basename "$f")" "$(readlink "$f" 2>/dev/null || echo '(not a symlink)')"
          stat -c '      mode=%A size=%s' "$f" 2>/dev/null
        done
      } >> "$result"
    fi
  fi
}

for kind in plain strings assets xib coredata; do
  probe "$kind"
done

echo "wrote $result"
