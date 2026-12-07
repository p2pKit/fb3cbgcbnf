#!/usr/bin/env bash
# Provision the pinned qualification baseline for Ice Cubes (Agent 05) on ubuntu-24.04.
#
#   setup-baseline.sh --mode sdk     # Swift 6.4.3 + LLVM 20 + pinned xtool + decrypted Xcode 27.2 SDK
#   setup-baseline.sh --mode sim     # Swift + LLVM + pinned x86sim + iOS 27.2 runtime + one booted phone
#   setup-baseline.sh --mode both
#
# Everything it installs lives in $RUNNER_TEMP (never /tmp). It writes PATH entries through
# $GITHUB_PATH and facts through $GITHUB_ENV when those exist, so later steps see them.
#
# Requires (as repository secrets, injected by the workflow):
#   IOS_LINUX_GHCR_TOKEN          read:packages on ghcr.io/ios-linux
#   QUALIFICATION_COMPONENT_AGE_IDENTITY  age identity for the encrypted Xcode store
# and the repository variable QUALIFICATION_COMPONENT_REGISTRY_REF.
#
# It never edits the application checkout and never writes outside $RUNNER_TEMP / $GITHUB_WORKSPACE.
set -euo pipefail

MODE=both
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE=$2; shift 2 ;;
    --mode=*) MODE=${1#*=}; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[[ "$MODE" =~ ^(sdk|sim|both)$ ]] || { echo "--mode must be sdk|sim|both" >&2; exit 2; }

group() { echo "::group::$*"; }
endgroup() { echo "::endgroup::"; }

: "${GITHUB_WORKSPACE:?run inside GitHub Actions}"
SIM_REPO=https://github.com/ios-linux/x86sim
SIM_REV=0b82626e615b3f3547b6d52e8d2c9a41e78e8391
SIM_RUNTIME=24B8117
# Fixed so later steps (and the ui-test-actions driver) can name the binary without an env context.
export X86SIM_CI_DIR="${X86SIM_CI_DIR:-$RUNNER_TEMP/x86sim-ci}"

# --- 1. The shared provisioner expects a vendored x86sim checkout at .deps/x86sim ------------
# `shared/provision-baseline.sh` calls $GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh and uses
# .deps/x86sim/tools/dev/actool, but that directory is not in this repository. Materialise it from
# the pinned public revision so the shared script runs unmodified.
materialise_deps() {
  group "materialise .deps/x86sim @ $SIM_REV"
  if [[ ! -x "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" ]]; then
    rm -rf "$GITHUB_WORKSPACE/.deps/x86sim"
    mkdir -p "$GITHUB_WORKSPACE/.deps"
    git init --quiet "$GITHUB_WORKSPACE/.deps/x86sim"
    git -C "$GITHUB_WORKSPACE/.deps/x86sim" remote add origin "$SIM_REPO"
    git -C "$GITHUB_WORKSPACE/.deps/x86sim" fetch --quiet --depth 1 origin "$SIM_REV"
    git -C "$GITHUB_WORKSPACE/.deps/x86sim" checkout --quiet --detach FETCH_HEAD
  fi
  test "$(git -C "$GITHUB_WORKSPACE/.deps/x86sim" rev-parse HEAD)" = "$SIM_REV" || {
    echo "::error::.deps/x86sim is not at the pinned revision"; exit 1; }
  endgroup
}

# --- 2. Host toolchains + pinned xtool -------------------------------------------------------
toolchains() {
  group "host toolchains (Swift 6.4.3, LLVM/Clang/lld 20)"
  bash "$GITHUB_WORKSPACE/shared/setup/swift-linux.sh"
  bash "$GITHUB_WORKSPACE/shared/setup/darwin-llvm.sh"
  sudo apt-get install -y --no-install-recommends oras jq unzip squashfs-tools zip
  endgroup
}

xtool_only() {
  group "pinned xtool AppImage"
  GH_TOKEN=$GHCR_TOKEN bash "$GITHUB_WORKSPACE/shared/provision-baseline.sh" --xtool-only
  xtool --version || true
  endgroup
}

# --- 3. Encrypted Xcode 27.2 SDK store -------------------------------------------------------
xcode_sdk() {
  group "receive + decrypt Xcode store, install Darwin SDK"
  local store="$RUNNER_TEMP/xcode-store"
  local artefact="$store/artifact.zip"
  rm -rf "$store"
  mkdir -p "$store/unpacked"
  export GH_TOKEN=$GHCR_TOKEN
  export PACKAGE_REGISTRY_REF=${QUALIFICATION_COMPONENT_REGISTRY_REF:?}
  export PACKAGE_AGE_IDENTITY=${AGE_IDENTITY:?}
  bash "$GITHUB_WORKSPACE/shared/setup/receive-xcode-registry.sh" "$store"
  unzip -q -o "$artefact" -d "$store/unpacked"
  rm -f "$artefact"

  # The store may hold a prebuilt SDK, an Xcode.xip, or an Xcode.app; handle each.
  local target
  target=$(find "$store/unpacked" -maxdepth 3 \( -name '*.xtoolsdk' -o -name 'Xcode*.xip' -o -name 'Xcode*.app' \) -print -quit)
  [[ -n "$target" ]] || { echo "::error::no .xtoolsdk/.xip/.app in the decrypted store"; ls -R "$store/unpacked" | head -50; exit 1; }
  case "$target" in
    *.xip)
      xtool sdk build "$target"
      xtool sdk install --slim
      ;;
    *)
      xtool sdk install --slim "$target"
      ;;
  esac
  xtool sdk status
  # Decrypted material never outlives this step.
  rm -rf "$store"
  endgroup
}

# --- 4. Pinned x86sim + runtime + one booted phone --------------------------------------------
x86sim() {
  group "pinned x86sim AppImage + iOS $SIM_RUNTIME runtime"
  materialise_deps
  GH_TOKEN=$GHCR_TOKEN bash "$GITHUB_WORKSPACE/shared/provision-baseline.sh" full
  x86sim version || true
  bash "$GITHUB_WORKSPACE/shared/setup/x86sim-fetch-runtime.sh" "$RUNNER_TEMP/evidence" "$SIM_RUNTIME"
  endgroup

  group "boot one $X86SIM_MODEL phone (fidelity $X86SIM_FIDELITY)"
  export X86SIM_CI_FIDELITY=${X86SIM_FIDELITY:-fast}
  export X86SIM_CI_MODEL=${X86SIM_MODEL:-iPhone 17 Pro}
  bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" prepare
  # `boot N` prints the device names; remember the first one for later steps.
  names=$(bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" boot 1 | tail -n 1)
  device=${names%%,*}
  [[ -n "$device" ]] || { echo "::error::x86sim boot returned no device name"; exit 1; }
  printf '%s\n' "$device" > "$RUNNER_TEMP/x86sim-device.txt"
  printf 'X86SIM_DEVICE=%s\nX86SIM_BIN=%s/bin/x86sim\n' "$device" "$X86SIM_CI_DIR" >> "$GITHUB_ENV"
  echo "booted: $device"
  endgroup
}

mkdir -p "$RUNNER_TEMP/evidence"

case "$MODE" in
  sdk)  toolchains; materialise_deps; xtool_only; xcode_sdk ;;
  sim)  toolchains; x86sim ;;
  both) toolchains; x86sim; xcode_sdk ;;
esac

echo "setup-baseline: $MODE complete"
