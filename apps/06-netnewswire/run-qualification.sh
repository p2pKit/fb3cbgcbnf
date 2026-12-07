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
#!/bin/sh
outdir=
prev=
for arg in "$@"; do
	case "$prev" in
		--output-directory|-o) outdir=$arg ;;
	esac
	case "$arg" in
		--output-directory=*|-o=*) outdir=${arg#*=} ;;
	esac
	prev=$arg
done
@XSIM@ tool xcstringstool "$@" || exit $?
# Swift Build's builtin-copyStrings requires an encoding it can detect. Apple's
# xcstringstool writes UTF-16 with a BOM; x86sim writes UTF-8 without one.
if [ -n "$outdir" ] && [ -d "$outdir" ]; then
	find "$outdir" -type f -name '*.strings' | while IFS= read -r file; do
		magic=$(od -An -tx1 -N2 "$file" 2>/dev/null | tr -d ' \n')
		[ "$magic" = "fffe" ] && continue
		[ "$magic" = "feff" ] && continue
		if iconv -f UTF-8 -t UTF-16LE "$file" > "$file.utf16" 2>/dev/null; then
			{ printf '\377\376'; cat "$file.utf16"; } > "$file.new"
			mv "$file.new" "$file"
		fi
		rm -f "$file.utf16"
	done
fi
XCSTRINGS
chmod 755 "$WORK_DIR/bin/xcstringstool"
sed -i "s|@XSIM@|$xsim|g" "$WORK_DIR/bin/xcstringstool"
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
export PYTHONDONTWRITEBYTECODE=1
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
		return 1
	}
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
	local mode=$1 fidelity=$2 device="nnw-$mode"
	local app="$EVIDENCE_DIR/build/release-sim/NetNewsWire.app"
	local out="$EVIDENCE_DIR/runtime/$mode"
	mkdir -p "$out"
	[[ -d "$app" ]] || { echo "missing simulator app for $mode" >&2; return 1; }

	say "runtime $mode ($fidelity)"
	if ! find "$X86SIM_DATA/runtimes" -maxdepth 1 -type d -name "*-$IOS_RUNTIME-*" 2>/dev/null | grep -q .; then
		echo "runtime $IOS_RUNTIME is not present; fetching into $X86SIM_DATA"
		x86sim runtime fetch "$IOS_RUNTIME" 2>&1 | tee "$out/runtime-fetch.log"
	fi

	x86sim device delete "$device" --stop >/dev/null 2>&1 || true
	x86sim device create --model "iPhone 17 Pro" "$device" 2>&1 | tee "$out/device-create.log"
	x86sim fidelity "$fidelity" 2>&1 | tee "$out/device-fidelity.log"
	x86sim start "$device" --wait 180 2>&1 | tee "$out/device-start.log"
	x86sim --phone "$device" wait home 900 2>&1 | tee "$out/device-home.log"

	set +e
	NNW_APP="$app" NNW_EVIDENCE="$out" NNW_MODE="$mode" NNW_DEVICE="$device" \
		NNW_DURATION=420 NNW_STABILITY_CYCLES=10 NNW_RECORD_VIDEO=1 NNW_VIDEO_SECS=15 \
		X86SIM_DATA="$X86SIM_DATA" X86SIM_CACHE="$X86SIM_CACHE" \
		bash "$APP_DIR/scripts/run-simulator-suite.sh" 2>&1 | tee "$out/suite.log"
	local suite_status=${PIPESTATUS[0]}
	set -e

	x86sim stop "$device" >/dev/null 2>&1 || true
	x86sim device delete "$device" --stop >/dev/null 2>&1 || true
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
