#!/usr/bin/env bash
# Verify #76: actool's default must emit UIColor symbol extensions for
# custom colour assets (systemBackgroundInverted) when the flag is omitted.
set -uo pipefail
: "${ACTOOL_BIN:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}"
out="$EVIDENCE_DIR/actool-probe"
mkdir -p "$out" "$WORK_DIR"
src="$WORK_DIR/app"
if [[ ! -d "$src/.git" ]]; then
  git clone --filter=blob:none --no-checkout https://github.com/nextcloud/ios.git "$src" >"$out/clone.log" 2>&1
fi
git -C "$src" fetch --depth 1 origin 3171ade58735a5e376f155e5bdc874d65bc27ea1 >>"$out/clone.log" 2>&1
git -C "$src" checkout --detach 3171ade58735a5e376f155e5bdc874d65bc27ea1 >>"$out/clone.log" 2>&1
"$ACTOOL_BIN" --version > "$out/actool-version.txt" 2>&1 || true
mkdir -p "$out/products"
"$ACTOOL_BIN" --compile "$out/products" \
  --platform iphonesimulator --minimum-deployment-target 17.0 \
  --target-device iphone --target-device ipad \
  --output-format human-readable-text \
  --generate-swift-asset-symbols "$out/GeneratedAssetSymbols.swift" \
  "$src/Brand/Custom.xcassets" "$src/iOSClient/Images.xcassets" \
  > "$out/actool.log" 2>&1
status=$?
echo "exit=$status" >> "$out/actool.log"
if [[ -f "$out/GeneratedAssetSymbols.swift" ]]; then
  cp "$out/GeneratedAssetSymbols.swift" "$out/GeneratedAssetSymbols.swift.txt"
  grep -n "systemBackgroundInverted\|extension UIKit.UIColor\|extension UIColor" "$out/GeneratedAssetSymbols.swift" > "$out/symbols-match.txt" 2>&1 || true
fi
ls -la "$out" > "$out/listing.txt" 2>&1
exit 0
