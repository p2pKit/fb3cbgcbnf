#!/usr/bin/env bash
# Entry point for ios-linux/ios-linux-qualification campaign-14app-runner.yml.
#
# The central runner has already provisioned xtool, x86sim, actool,
# ui-test-actions, the pinned Xcode 27.2 slim SDK, and removed all secrets.
# This script only consumes those exports and the campaign checkout.
#
# Phases: QUAL_PHASE=build | runtime | all ; QUAL_MODE=1x | 2x | both
set -euo pipefail

: "${CAMPAIGN_DIR:?}" "${APP_DIR:?}" "${WORK_DIR:?}" "${EVIDENCE_DIR:?}" "${UITA_DIR:?}"
QUAL_PHASE=${QUAL_PHASE:-all}
QUAL_MODE=${QUAL_MODE:-both}
NNW_COMMIT=${NNW_COMMIT:-70d7fd2ff0be060d0dee5cc2a1caade89ada8827}
NNW_REPOSITORY=${NNW_REPOSITORY:-https://github.com/Ranchero-Software/NetNewsWire.git}
IOS_RUNTIME=${QUALIFICATION_IOS_BUILD:-24B8117}
EVIDENCE_DIR=$(realpath -e -- "$EVIDENCE_DIR")
mkdir -p "$EVIDENCE_DIR"/{logs,build,runtime}

export PATH="${LLVM_HOME:-/usr/lib/llvm-20}/bin:$PATH"
# x86sim-libimobiledevice.sh exports a private libcurl/nghttp2 into
# LD_LIBRARY_PATH. That shadows the system libcurl and breaks git-remote-https
# (used by SwiftPM to fetch Zip). The xtool wrapper sets its own library path.
unset LD_LIBRARY_PATH PKG_CONFIG_PATH
# SwiftPM shells out to git; xtool's wrapper exports its bundled libraries to
# every child, which shadows the system libcurl/nghttp2 pair and aborts
# git-remote-https. Keep a sanitized git early in PATH for fetch/clone only.
mkdir -p "$WORK_DIR/bin"
cat > "$WORK_DIR/bin/git" <<'GIT'
#!/bin/sh
unset LD_LIBRARY_PATH
exec /usr/bin/git "$@"
GIT
chmod 755 "$WORK_DIR/bin/git"
# Swift Build invokes xcstringstool/momc from the SDK toolchain. The central
# runner installs only actool; expose x86sim's pinned implementations.
real_swift=$(command -v swift)
xsim=$(command -v x86sim)
export X86SIM_DATA=${X86SIM_DATA:-/mnt/x86sim/data}
export X86SIM_CACHE=${X86SIM_CACHE:-/mnt/x86sim/cache}
mkdir -p "$WORK_DIR/home" "$WORK_DIR/xdg/data" "$WORK_DIR/xdg/cache"
# Swift Build launches resource tools with a stripped environment. x86Sim's
# xcstringstool still needs HOME/XDG roots, so provide private, writable ones.
export NNW_XSIM="$xsim"
cat > "$WORK_DIR/bin/xcstringstool" <<'XCSTRINGS'
#!/usr/bin/env python3
"""Minimal xcstringstool compile for Linux qualification.

x86sim's pinned xcstringstool currently fails under Swift Build's stripped
environment (`mkdir /.local`), so compile the catalog's source-language strings
directly. English keys are the catalog values; UI falls back to them exactly as
an uncompiled .xcstrings would. This does not modify the application.
"""
import json
import os
import sys
from pathlib import Path

args = sys.argv[1:]
if not args:
    sys.exit(0)
mode = args[0]
if mode not in ("compile", "generate-symbols"):
    sys.exit(0)
input_path = None
outdir = None
languages = []
i = 0
while i < len(args):
    arg = args[i]
    if arg in ("--output-directory", "-o") and i + 1 < len(args):
        outdir = args[i + 1]; i += 2; continue
    if arg.startswith("--output-directory="):
        outdir = arg.split("=", 1)[1]; i += 1; continue
    if arg in ("--language", "-l") and i + 1 < len(args):
        languages.append(args[i + 1]); i += 2; continue
    if arg.startswith("--language="):
        languages.append(arg.split("=", 1)[1]); i += 1; continue
    if not arg.startswith("-"):
        input_path = arg
    i += 1
if not input_path or not outdir:
    sys.exit(0)
if mode == "generate-symbols":
    # ActivityLog does not reference generated symbols; an empty valid source
    # keeps Swift Build's explicit module build satisfied.
    target = Path(outdir) / f"GeneratedStringSymbols_{Path(input_path).stem}.swift"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text("import Foundation\n")
    sys.exit(0)
try:
    catalog = json.loads(Path(input_path).read_text(encoding="utf-8"))
except Exception:
    sys.exit(1)
strings = catalog.get("strings") or {}
source = catalog.get("sourceLanguage") or "en"
if not languages:
    languages = sorted({source} | {lang for entry in strings.values()
                                   for lang in (entry.get("localizations") or {})})
for lang in languages:
    lines = []
    for key, entry in strings.items():
        value = key
        localizations = entry.get("localizations") or {}
        unit = (localizations.get(lang) or {}).get("stringUnit") or {}
        if unit.get("value") is not None:
            value = unit["value"]
        elif lang != source:
            continue
        escaped_key = key.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
        escaped_value = str(value).replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
        lines.append(f'"{escaped_key}" = "{escaped_value}";')
    if not lines:
        continue
    directory = Path(outdir) / f"{lang}.lproj"
    directory.mkdir(parents=True, exist_ok=True)
    data = ("\n".join(lines) + "\n").encode("utf-16")
    (directory / f"{Path(input_path).stem}.strings").write_bytes(b"\xff\xfe" + data[2:])
sys.exit(0)
XCSTRINGS
chmod 755 "$WORK_DIR/bin/xcstringstool"
for tool in momc ibtool; do
	cat > "$WORK_DIR/bin/$tool" <<EOF
#!/bin/sh
export HOME="\${HOME:-$WORK_DIR/home}"
export XDG_DATA_HOME="\${XDG_DATA_HOME:-$WORK_DIR/xdg/data}"
export XDG_CACHE_HOME="\${XDG_CACHE_HOME:-$WORK_DIR/xdg/cache}"
export X86SIM_DATA="\${X86SIM_DATA:-/mnt/x86sim/data}"
export X86SIM_CACHE="\${X86SIM_CACHE:-/mnt/x86sim/cache}"
exec "$xsim" tool $tool "\$@"
EOF
	chmod 755 "$WORK_DIR/bin/$tool"
done
# Swift Build resolves toolchain tools from the platform/toolset bins and
# creates a shim in the package's .xtool-tmp. Seed both locations.
for dir in \
	"${SWIFT_SDK_BUNDLE:-}/toolset/bin" \
	"${SWIFT_SDK_BUNDLE:-}/Developer/Platforms/iPhoneSimulator.platform/Developer/usr/bin" \
	"${SWIFT_SDK_BUNDLE:-}/Developer/Platforms/iPhoneOS.platform/Developer/usr/bin"; do
	[[ -d "$dir" ]] || continue
	for tool in xcstringstool momc; do
		ln -sf "$WORK_DIR/bin/$tool" "$dir/$tool"
	done
done
# xtool creates Package.swift in xtool/.xtool-tmp and then invokes `swift`.
# Seed the tool shims as soon as that directory exists.
export NNW_TOOLBIN="$WORK_DIR/bin" NNW_REAL_SWIFT="$real_swift"
cat > "$WORK_DIR/bin/swift" <<'SWIFT_WRAPPER'
#!/bin/sh
if [ -d xtool/.xtool-tmp ]; then
	for tool in xcstringstool momc; do
		if [ ! -x "xtool/.xtool-tmp/$tool" ]; then
			printf '#!/bin/sh\nexec "%s/%s" "$@"\n' "$NNW_TOOLBIN" "$tool" > "xtool/.xtool-tmp/$tool"
			chmod 755 "xtool/.xtool-tmp/$tool"
		fi
	done
fi
exec "$NNW_REAL_SWIFT" "$@"
SWIFT_WRAPPER
chmod 755 "$WORK_DIR/bin/swift"
export PATH="$WORK_DIR/bin:$PATH"

# The encrypted store is a raw Xcode SDK tree. Swift Build on Linux has no
# tapi binary, so disable intermediate text-based stub generation for the
# disposable SDK copy (x86sim applies the same defaults in its own setup).
if [[ -n "${SWIFT_SDK_BUNDLE:-}" ]]; then
	python3 - "$SWIFT_SDK_BUNDLE" <<'PATCH_SDK'
import json
import plistlib
import sys
from pathlib import Path

bundle = Path(sys.argv[1])
defaults = {
    "GENERATE_INTERMEDIATE_TEXT_BASED_STUBS": "NO",
    "GENERATE_TEXT_BASED_STUBS": "NO",
    "STRINGS_FILE_INPUT_ENCODING": "utf-8",
    "STRINGS_FILE_OUTPUT_ENCODING": "binary",
}
for plist in bundle.glob("Developer/Platforms/*.platform/Developer/SDKs/*.sdk/SDKSettings.plist"):
    try:
        data = plistlib.loads(plist.read_bytes())
    except Exception:
        continue
    props = data.setdefault("DefaultProperties", {})
    changed = False
    for key, value in defaults.items():
        if props.get(key) != value:
            props[key] = value
            changed = True
    if changed:
        plist.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))
for js in bundle.glob("Developer/Platforms/*.platform/Developer/SDKs/*.sdk/SDKSettings.json"):
    try:
        data = json.loads(js.read_text())
    except Exception:
        continue
    props = data.setdefault("DefaultProperties", {})
    for key, value in defaults.items():
        props[key] = value
    js.write_text(json.dumps(data, indent=1) + "\n")
print("patched Swift SDK default properties")
PATCH_SDK
fi

export PYTHONDONTWRITEBYTECODE=1
if ! command -v rsvg-convert >/dev/null 2>&1; then
	sudo apt-get -o Acquire::Retries=3 update -qq
	sudo apt-get -o Acquire::Retries=3 install -y --no-install-recommends librsvg2-bin
fi
export X86SIM_NO_AUTO_AOT=${X86SIM_NO_AUTO_AOT:-1}
export X86SIM_OS_LOG=${X86SIM_OS_LOG:-none}
export LP_NUM_THREADS=${LP_NUM_THREADS:-2}
if [[ ! -d "$X86SIM_DATA" ]]; then
	sudo install -d -o "$(id -u)" -g "$(id -g)" "$X86SIM_DATA" "$X86SIM_CACHE" 2>/dev/null || true
fi
mkdir -p "$X86SIM_DATA" "$X86SIM_CACHE" 2>/dev/null || {
	export X86SIM_DATA="$WORK_DIR/x86sim/data"
	export X86SIM_CACHE="$WORK_DIR/x86sim/cache"
	mkdir -p "$X86SIM_DATA" "$X86SIM_CACHE"
}

device=
cleanup_runtime() {
	jobs -p 2>/dev/null | xargs -r kill 2>/dev/null || true
	if [[ -n "${device:-}" ]]; then
		x86sim shutdown "$device" >/dev/null 2>&1 || true
		x86sim stop "$device" >/dev/null 2>&1 || true
	fi
	pkill -9 -f 'x86sim' 2>/dev/null || true
	pkill -9 -f 'session.py.*nnw' 2>/dev/null || true
	pkill -9 -f 'rss-server.py' 2>/dev/null || true
}
trap cleanup_runtime EXIT
phase_start=$(date +%s)
say() { printf '\n===== %s =====\n' "$*"; }

say "environment"
{
	printf 'netnewswire_commit=%s\n' "$NNW_COMMIT"
	printf 'phase=%s\nmode=%s\n' "$QUAL_PHASE" "$QUAL_MODE"
	printf 'runner=ubuntu-24.04 %s\n' "$(uname -m)"
	printf 'cpu=%s\n' "$(nproc)"
	printf 'mem_kb=%s\n' "$(awk '/MemTotal/{print $2}' /proc/meminfo)"
	printf 'disk_free_kb=%s\n' "$(df -Pk "$WORK_DIR" | awk 'NR==2{print $4}')"
	printf 'xtool=%s\n' "$(command -v xtool)"
	printf 'xtool_bin=%s\n' "${XTOOL_BIN:-}"
	printf 'x86sim=%s\n' "$(command -v x86sim)"
	printf 'actool=%s\n' "$(command -v actool)"
	printf 'uita=%s\n' "$UITA_DIR"
	printf 'sdkroot_sim=%s\n' "${SDKROOT_SIM:-}"
	printf 'sdkroot_ios=%s\n' "${SDKROOT_IOS:-}"
	xtool --version 2>&1 | head -n2 || true
	swift --version 2>&1 | head -n2 || true
	clang --version 2>&1 | head -n1 || true
	x86sim version 2>&1 | head -n2 || true
	command -v llvm-install-name-tool || true
	command -v llvm-otool || true
	command -v dsymutil || true
} | tee "$EVIDENCE_DIR/environment.txt"

nnw="$WORK_DIR/netnewswire"
if [[ ! -d "$nnw/.git" ]]; then
	say "clone NetNewsWire $NNW_COMMIT"
	git init -q "$nnw"
	git -C "$nnw" remote add origin "$NNW_REPOSITORY"
	git -C "$nnw" fetch -q --depth 1 origin "$NNW_COMMIT"
	git -C "$nnw" checkout -q --detach FETCH_HEAD
fi
actual=$(git -C "$nnw" rev-parse HEAD)
[[ "$actual" == "$NNW_COMMIT" ]] || { echo "checkout is $actual, expected $NNW_COMMIT" >&2; exit 3; }
git -C "$nnw" status --porcelain --untracked-files=no > "$EVIDENCE_DIR/git-status.txt"

say "prepare read-only source and probe"
bash "$APP_DIR/scripts/prepare-source.sh" --source "$nnw" --probe "$APP_DIR/probe" \
	2>&1 | tee "$EVIDENCE_DIR/logs/prepare.log"

build_variant() {
	local configuration=$1 triple=$2 manifest=$3 name=$4 ipa=$5
	local started=$SECONDS
	say "build $name"
	bash "$APP_DIR/scripts/build-modules.sh" --source "$nnw" \
		--configuration "$configuration" --triple "$triple" \
		>"$EVIDENCE_DIR/logs/$name-modules.log" 2>&1 || {
		cp "$EVIDENCE_DIR/logs/$name-modules.log" "$EVIDENCE_DIR/logs/$name-modules-failure.log" || true
		return 1
	}
	local args=(--source "$nnw" --manifest "$manifest" --configuration "$configuration"
		--triple "$triple" --evidence "$EVIDENCE_DIR/build" --name "$name")
	[[ "$ipa" == true ]] && args+=(--ipa)
	bash "$APP_DIR/scripts/build-app.sh" "${args[@]}" \
		>"$EVIDENCE_DIR/logs/$name-app.log" 2>&1 || {
		cp "$EVIDENCE_DIR/logs/$name-app.log" "$EVIDENCE_DIR/logs/$name-app-failure.log" || true
		cp -R "$nnw/.nnw-stage/logs" "$EVIDENCE_DIR/build/$name-stage-logs" 2>/dev/null || true
		return 1
	}
	cp -R "$nnw/.nnw-stage/logs" "$EVIDENCE_DIR/build/$name-stage-logs" 2>/dev/null || true
	printf 'variant=%s status=success seconds=%s\n' "$name" "$((SECONDS - started))" \
		>> "$EVIDENCE_DIR/build/timings.txt"
}

# The work directory is ephemeral, so every phase run performs the build; a
# runtime-only dispatch still needs its .app.
build_status=success
if ! build_variant debug arm64-apple-ios-simulator "$APP_DIR/xtool.yml" debug-sim false; then
	build_status=failed
fi
if [[ "$build_status" == success ]]; then
	if ! build_variant release arm64-apple-ios-simulator "$APP_DIR/xtool.yml" release-sim false; then
		build_status=failed
	fi
fi
if [[ "$build_status" == success ]]; then
	if ! build_variant release arm64-apple-ios "$APP_DIR/xtool-device.yml" release-device true; then
		build_status=failed
	fi
fi
printf 'build_status=%s\n' "$build_status" > "$EVIDENCE_DIR/build/status.txt"

if [[ "$build_status" != success ]]; then
	echo "build failed; stopping before runtime" >&2
	printf 'overall_status=build-failed\n' > "$EVIDENCE_DIR/status.txt"
	exit 1
fi

run_mode() {
	local mode=$1
	local fidelity=$2
	local device="nnw-$mode"
	local app="$EVIDENCE_DIR/build/release-sim/NetNewsWire.app"
	local out="$EVIDENCE_DIR/runtime/$mode"
	mkdir -p "$out"
	[[ -d "$app" ]] || { echo "missing simulator app for $mode" >&2; return 1; }

	say "runtime $mode ($fidelity)"
	if ! find "$X86SIM_DATA/runtimes" -maxdepth 1 -type d -name "*-$IOS_RUNTIME-*" 2>/dev/null | grep -q .; then
		echo "runtime $IOS_RUNTIME is not present; fetching into $X86SIM_DATA"
		x86sim runtime fetch "$IOS_RUNTIME" >>"$out/runtime-fetch.log" 2>&1
	fi

	x86sim device delete "$device" --stop >/dev/null 2>&1 || true
	x86sim device create --model "iPhone 17 Pro" "$device" >>"$out/device-create.log" 2>&1
	x86sim fidelity "$fidelity" >>"$out/device-fidelity.log" 2>&1
	setsid x86sim start "$device" --wait 180 </dev/null >>"$out/device-start.log" 2>&1
	x86sim --phone "$device" wait home 900 >>"$out/device-home.log" 2>&1

	set +e
	NNW_APP="$app" NNW_EVIDENCE="$out" NNW_MODE="$mode" NNW_DEVICE="$device" \
		NNW_DURATION=150 NNW_STABILITY_CYCLES=10 NNW_RECORD_VIDEO=1 NNW_VIDEO_SECS=15 \
		X86SIM_DATA="$X86SIM_DATA" X86SIM_CACHE="$X86SIM_CACHE" \
		timeout 900 bash "$APP_DIR/scripts/run-simulator-suite.sh" 2>&1 | tee "$out/suite.log"
	local suite_status=${PIPESTATUS[0]}
	set -e

	timeout 60 x86sim stop "$device" >/dev/null 2>&1 || true
	timeout 60 x86sim device delete "$device" --stop >/dev/null 2>&1 || true
	printf 'mode=%s suite_status=%s\n' "$mode" "$suite_status" >> "$EVIDENCE_DIR/runtime/status.txt"
	return "$suite_status"
}

runtime_status=not-run
if [[ "$QUAL_PHASE" == runtime || "$QUAL_PHASE" == all ]]; then
	runtime_status=success
	case "$QUAL_MODE" in
		1x) run_mode 1x fast || runtime_status=failed ;;
		2x) run_mode 2x high || runtime_status=failed ;;
		both)
			run_mode 1x fast || runtime_status=failed
			run_mode 2x high || runtime_status=failed
			;;
		*) echo "bad QUAL_MODE: $QUAL_MODE" >&2; exit 2 ;;
	esac
fi

printf 'build_status=%s\nruntime_status=%s\nphase=%s\nmode=%s\n' \
	"$build_status" "$runtime_status" "$QUAL_PHASE" "$QUAL_MODE" > "$EVIDENCE_DIR/status.txt"
printf 'total_seconds=%s\n' "$(( $(date +%s) - phase_start ))" >> "$EVIDENCE_DIR/status.txt"
cat "$EVIDENCE_DIR/status.txt"

[[ "$runtime_status" != failed ]]
