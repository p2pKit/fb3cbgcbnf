#!/usr/bin/env bash
# Cross-build the wireguard-go c-archive for Apple platforms on Linux.
#
# This script is harness code: it replaces (does not modify) the application's
# `Sources/WireGuardKitGo/Makefile`, whose PBXLegacyTarget route assumes macOS (`xcrun`,
# `lipo`, macOS `sed -i ''`, Xcode-injected DEPLOYMENT_TARGET_CLANG_* build settings).
#
# It performs exactly what the Makefile performs, translated to the pinned Linux toolchain:
#   1. copy the host GOROOT into the build tree and apply the app's own
#      goruntime-boottime-over-monotonic.diff (same `patch` invocation),
#   2. regenerate wireguard-go-version.h with the Makefile's own sed expression,
#   3. `go build -buildmode c-archive` with CGO enabled, CC pinned to an Apple target triple
#      and -isysroot pointing at the iOS SDK extracted from the Xcode store,
#   4. stage libwg-go.a where xtool.yml's `-Lbuild/go` expects it.
#
# Nothing is written outside <app-tree>/build/ (gitignored by the application).
#
# Usage:
#   build-go-bridge.sh --app-tree DIR --triple arm64-apple-ios-simulator|arm64-apple-ios \
#                      [--sdkroot PATH_TO_iPhoneOS.sdk|iPhoneSimulator.sdk] [--configuration debug|release]
#
# Exit codes: 0 built, 2 usage, 3 missing tool, 4 patch failed, 5 go build failed, 6 bad artefact.
set -euo pipefail

APP_TREE=""
TRIPLE=""
SDKROOT="${SDKROOT:-}"
CONFIGURATION="debug"

usage() { sed -n '2,26p' "$0"; exit 2; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app-tree) APP_TREE="${2:-}"; shift 2 ;;
    --triple) TRIPLE="${2:-}"; shift 2 ;;
    --sdkroot) SDKROOT="${2:-}"; shift 2 ;;
    --configuration) CONFIGURATION="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

[[ -n "$APP_TREE" && -d "$APP_TREE" ]] || { echo "missing --app-tree" >&2; exit 2; }
case "$TRIPLE" in
  arm64-apple-ios-simulator) GOARCH=arm64; CGO_TARGET="arm64-apple-ios15.0-simulator"; SDK_NAME="iPhoneSimulator.sdk" ;;
  arm64-apple-ios)           GOARCH=arm64; CGO_TARGET="arm64-apple-ios15.0";            SDK_NAME="iPhoneOS.sdk" ;;
  *) echo "unsupported --triple '$TRIPLE'" >&2; exit 2 ;;
esac

APP_TREE="$(cd "$APP_TREE" && pwd)"
GO_DIR="$APP_TREE/Sources/WireGuardKitGo"
[[ -f "$GO_DIR/Makefile" && -f "$GO_DIR/api-apple.go" ]] || { echo "not a wireguard-apple tree: $APP_TREE" >&2; exit 2; }

BUILD_ROOT="$APP_TREE/build/go"
BUILDDIR="$BUILD_ROOT/tmp/$TRIPLE"
STAGE="$BUILD_ROOT"           # xtool.yml links with -Lbuild/go
mkdir -p "$BUILDDIR" "$BUILD_ROOT/go-mod-cache" "$BUILD_ROOT/go-path"

log() { printf '[go-bridge] %s\n' "$*" >&2; }

# --- tool checks ------------------------------------------------------------------------------
for tool in go rsync patch sed; do
  command -v "$tool" >/dev/null || { log "MISSING TOOL: $tool"; exit 3; }
done
command -v clang-20 >/dev/null && CC_BIN="$(command -v clang-20)" || {
  command -v clang >/dev/null && CC_BIN="$(command -v clang)" || { log "MISSING TOOL: clang"; exit 3; }
}

# --- SDK root ---------------------------------------------------------------------------------
if [[ -z "$SDKROOT" ]]; then
  for candidate in \
    "$HOME/.swiftpm/swift-sdks/darwin.artifactbundle/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk" \
    "$HOME/.swiftpm/swift-sdks/darwin.artifactbundle/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk"
  do
    [[ -d "$candidate" ]] && SDKROOT="$candidate" && break
  done
fi
if [[ -z "$SDKROOT" ]]; then
  SDKROOT="$(find "$HOME/.swiftpm/swift-sdks" -maxdepth 7 -type d -name "$SDK_NAME" 2>/dev/null | head -n1 || true)"
fi
[[ -n "$SDKROOT" && -d "$SDKROOT" ]] || { log "could not locate $SDK_NAME; pass --sdkroot"; exit 3; }
if [[ ! -d "$SDKROOT/usr/include" && ! -d "$SDKROOT/System/Library/Frameworks" ]]; then
  log "SDK root looks neither like a Darwin SDK with headers nor with frameworks: $SDKROOT"
  log "contents: $(ls -1 "$SDKROOT" 2>/dev/null | head -n 8 | tr '\n' ' ')"
  exit 3
fi
if [[ ! -d "$SDKROOT/usr/include" ]]; then
  log "note: $SDKROOT has no usr/include at top level; cgo will rely on the SDK's header layout"
fi

log "app tree     : $APP_TREE"
log "triple       : $TRIPLE (GOOS=ios GOARCH=$GOARCH)"
log "sdk root     : $SDKROOT"
log "go           : $(go version)"
log "clang        : $CC_BIN ($("$CC_BIN" --version | head -n1))"

# --- CC wrapper: force an Apple target from a Linux host ---------------------------------------
CC_WRAPPER="$BUILDDIR/cc-${TRIPLE}"
cat > "$CC_WRAPPER" <<WRAP
#!/usr/bin/env bash
exec "$CC_BIN" -target $CGO_TARGET -isysroot "$SDKROOT" "\$@"
WRAP
chmod 755 "$CC_WRAPPER"

# --- 1. private GOROOT + the application's runtime patch --------------------------------------
REAL_GOROOT="$(go env GOROOT)"
GOROOT_COPY="$BUILDDIR/goroot"
if [[ ! -f "$GOROOT_COPY/.prepared" ]]; then
  log "copying GOROOT ($REAL_GOROOT) -> $GOROOT_COPY"
  rm -rf "$GOROOT_COPY"
  mkdir -p "$GOROOT_COPY"
  rsync -a --delete --exclude=pkg/obj/go-build "$REAL_GOROOT/" "$GOROOT_COPY/"
  # reflog-free copy of permissions is fine; make the patched tree writable
  chmod -R u+w "$GOROOT_COPY"
  set +e
  patch_out=$(cd "$GOROOT_COPY" && cat "$GO_DIR"/goruntime-*.diff | patch -p1 -f -N -r- 2>&1)
  patch_rc=$?
  set -e
  printf '%s\n' "$patch_out" | sed 's/^/[go-bridge][patch] /' >&2
  if [[ $patch_rc -ne 0 ]]; then
    # The Makefile uses `-f -N -r-`; an already-applied hunk or a drifted Go runtime both show up
    # here. Report the real patch output and stop: silently continuing would ship an unpatched
    # nanotime and change device sleep semantics.
    log "goruntime-boottime-over-monotonic.diff did NOT apply to Go $(go env GOVERSION) (rc=$patch_rc)"
    exit 4
  fi
  touch "$GOROOT_COPY/.prepared"
else
  log "reusing prepared GOROOT copy"
fi

# --- 2. wireguard-go-version.h (the Makefile's own sed expression) -----------------------------
VERSION_H="$STAGE/wireguard-go-version.h"
( cd "$GO_DIR" && sed -E -n 's/.*golang\.zx2c4\.com\/wireguard +v[0-9.]+-[0-9]+-([0-9a-f]{8})[0-9a-f]{4}.*/#define WIREGUARD_GO_VERSION "\1"/p' go.mod ) > "$VERSION_H"
[[ -s "$VERSION_H" ]] || { log "failed to derive WIREGUARD_GO_VERSION from go.mod"; exit 6; }
log "version header: $(cat "$VERSION_H")"

# --- 3. go build -buildmode c-archive ---------------------------------------------------------
OUT="$BUILDDIR/libwg-go.a"
rm -f "$OUT" "$BUILDDIR/libwg-go.h"
log "building c-archive (this downloads modules from proxy.golang.org)…"
set +e
(
  cd "$GO_DIR"
  env \
    GOROOT="$GOROOT_COPY" \
    GOOS=ios GOARCH="$GOARCH" CGO_ENABLED=1 \
    CC="$CC_WRAPPER" \
    CGO_CFLAGS="-target $CGO_TARGET -isysroot $SDKROOT -O2 -fno-omit-frame-pointer" \
    CGO_LDFLAGS="-target $CGO_TARGET -isysroot $SDKROOT" \
    GOFLAGS="-mod=mod" \
    GOPATH="$BUILD_ROOT/go-path" \
    GOMODCACHE="$BUILD_ROOT/go-mod-cache" \
    GOTOOLCHAIN=local \
    go build -ldflags=-w -trimpath -v -o "$OUT" -buildmode c-archive
) 2>&1 | sed 's/^/[go-bridge][go] /' >&2
go_rc=${PIPESTATUS[0]}
set -e
if [[ $go_rc -ne 0 || ! -f "$OUT" ]]; then
  log "go build -buildmode c-archive FAILED (rc=$go_rc)"
  exit 5
fi

# --- 4. stage + verify ------------------------------------------------------------------------
install -m 644 "$OUT" "$STAGE/libwg-go.a"
if command -v llvm-objdump-20 >/dev/null; then OBJDUMP=llvm-objdump-20
elif command -v llvm-objdump >/dev/null; then OBJDUMP=llvm-objdump
else OBJDUMP=""; fi

ARCH_INFO="unverified"
if [[ -n "$OBJDUMP" ]]; then
  ARCH_INFO="$("$OBJDUMP" --archive-headers "$STAGE/libwg-go.a" 2>/dev/null | head -n2 | tr '\n' ' ' || true)"
fi
SIZE="$(stat -c %s "$STAGE/libwg-go.a")"
log "staged $STAGE/libwg-go.a ($SIZE bytes) arch-info: ${ARCH_INFO:0:120}"

if [[ "$SIZE" -lt 1000000 ]]; then
  log "libwg-go.a is implausibly small ($SIZE bytes) — refusing to continue"
  exit 6
fi

python3 - "$BUILD_ROOT/receipt-$TRIPLE.json" "$TRIPLE" "$GOARCH" "$CC_BIN" "$CGO_TARGET" \
         "$SDKROOT" "$SIZE" "$STAGE/libwg-go.a" "$VERSION_H" <<'PYRECEIPT'
import json, sys, subprocess
(path, triple, goarch, cc, cc_target, sdkroot, size, staged, version_h) = sys.argv[1:10]
header = open(version_h).read().strip()
ver = subprocess.run(["go", "env", "GOVERSION"], capture_output=True, text=True).stdout.strip()
json.dump({
    "triple": triple, "go_version": ver, "goos": "ios", "goarch": goarch,
    "cgo_enabled": "1", "cc": cc, "cc_target": cc_target, "sdkroot": sdkroot,
    "applied_runtime_patch": "goruntime-boottime-over-monotonic.diff",
    "wireguard_go_version_header": header,
    "archive_bytes": int(size), "staged_at": staged,
}, open(path, "w"), indent=2)
PYRECEIPT
log "receipt: $BUILD_ROOT/receipt-$TRIPLE.json"
log "OK"
