#!/usr/bin/env bash
# Minimal probe: does the pinned x86sim `tool ibtool` apply PR #53's strip/inject
# path to TLPhotosPickerViewController.xib outside xcodebuild?
set -uo pipefail
: "${X86SIM_BIN:?}" "${EVIDENCE_DIR:?}" "${WORK_DIR:?}" "${SWIFT_SDK_BUNDLE:?}"
out="$EVIDENCE_DIR/ibtool-probe"
mkdir -p "$out" "$WORK_DIR"
src="$WORK_DIR/TLPhotoPicker"
if [[ ! -d "$src/.git" ]]; then
  git clone --filter=blob:none --no-checkout https://github.com/tilltue/TLPhotoPicker.git "$src" >"$out/clone.log" 2>&1
fi
git -C "$src" fetch --depth 1 origin bf441c101d15634ce62b7e9c2f31e9365de31021 >>"$out/clone.log" 2>&1
git -C "$src" checkout --detach bf441c101d15634ce62b7e9c2f31e9365de31021 >>"$out/clone.log" 2>&1
xib="$src/TLPhotoPicker/Classes/TLPhotosPickerViewController.xib"
export SWEETPAD_DARWIN_SDK="$SWIFT_SDK_BUNDLE" DARWIN_SDK_BUNDLE="$SWIFT_SDK_BUNDLE"
"$X86SIM_BIN" version > "$out/x86sim-version.txt" 2>&1 || true
"$X86SIM_BIN" tool ibtool --version > "$out/ibtool-version.txt" 2>&1 || true
"$X86SIM_BIN" dev setup swiftbuild > "$out/setup.log" 2>&1 || true
unset X86SIM_IBTOOL_STRICT
"$X86SIM_BIN" tool ibtool --errors --warnings --notices --module TLPhotoPicker_TLPhotoPicker \
  --compile "$out/TLPhotosPickerViewController.nib" "$xib" > "$out/probe.log" 2>&1
status=$?
echo "exit=$status" >> "$out/probe.log"
ls -la "$out" > "$out/listing.txt" 2>&1
exit 0
