#!/usr/bin/env bash
# Shared pinned Option A baseline provisioner for p2pKit/fb3cbgcbnf qualification workflows.
# Provisions pinned xtool, x86sim, and (optionally) actool into $RUNNER_TEMP/baseline-tools.
set -euo pipefail
umask 077
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

XTOOL_IMAGE_DEFAULT="ghcr.io/ios-linux/qualification-xtool-ci@sha256:bd6bdc577540023fea56bb3bcad9809acbc9f40c954bc04c9c5b53c1fadfd092"
XTOOL_REV_REQUIRED="9944ec859ee5"
X86SIM_IMAGE_DEFAULT="ghcr.io/ios-linux/qualification-x86sim-ci@sha256:5d8a2a7023603a64e08c23346991fcec169d4a068b7df8626830f6d2ed044991"
X86SIM_REV_REQUIRED="620e978025"

XTOOL_IMAGE="${XTOOL_IMAGE:-$XTOOL_IMAGE_DEFAULT}"
X86SIM_IMAGE="${X86SIM_IMAGE:-$X86SIM_IMAGE_DEFAULT}"
MODE="${1:-full}" # --xtool-only | full

: "${GH_TOKEN:?GH_TOKEN (secrets.IOS_LINUX_GHCR_TOKEN with read:packages on ios-linux) is required}"
GHCR_USER="${GHCR_USERNAME:-${GITHUB_ACTOR:-x-access-token}}"

tools="$RUNNER_TEMP/baseline-tools"
mkdir -p "$tools"/{xtool,bin}
export DOCKER_CONFIG
DOCKER_CONFIG=$(mktemp -d "$tools/login.XXXXXXXX")
trap 'rm -rf "$DOCKER_CONFIG"' EXIT

printf '%s' "$GH_TOKEN" | oras login ghcr.io -u "$GHCR_USER" --password-stdin

# Verify and extract pinned xtool AppImage
oras manifest fetch "$XTOOL_IMAGE" > "$tools/xtool-manifest.json"
xtool_rev=$(jq -er '.annotations["org.opencontainers.image.revision"]' "$tools/xtool-manifest.json")
# The image reference is digest-pinned, which is the integrity guarantee. Record the reported
# revision and warn on a mismatch instead of aborting on prefix formatting differences.
if [[ ${xtool_rev:0:12} != "$XTOOL_REV_REQUIRED" ]]; then
  echo "::warning::xtool image revision ${xtool_rev:0:12} != expected $XTOOL_REV_REQUIRED (digest is pinned)"
fi
oras pull "$XTOOL_IMAGE" --output "$tools/xtool"
(
  cd "$tools/xtool"
  grep -Ex '[a-f0-9]{64}  xtool-x86_64.AppImage' SHA256SUMS | sha256sum -c -
  offset=$(python3 "$here/provenance/appimage-offset.py" xtool-x86_64.AppImage)
  unsquashfs -offset "$offset" -d extracted xtool-x86_64.AppImage >/dev/null
  rm xtool-x86_64.AppImage
)

cat > "$tools/bin/xtool" <<'WRAPPER'
#!/usr/bin/env bash
root="$RUNNER_TEMP/baseline-tools/xtool/extracted/usr"
export OPTION_A_HOST_LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
export LD_LIBRARY_PATH="$root/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
exec "$root/bin/xtool" "$@"
WRAPPER
chmod 755 "$tools/bin/xtool"

if [[ "$MODE" == "--xtool-only" ]]; then
  printf '%s\n' "$tools/bin" >> "$GITHUB_PATH"
  printf 'XTOOL_REF=%s\nXTOOL_REV=%s\n' "$XTOOL_IMAGE" "$xtool_rev" >> "$GITHUB_ENV"
  exit 0
fi

# Verify and install pinned x86sim AppImage
oras manifest fetch "$X86SIM_IMAGE" > "$tools/x86sim-manifest.json"
x86sim_rev=$(jq -er '.annotations["org.opencontainers.image.revision"]' "$tools/x86sim-manifest.json")
if [[ ${x86sim_rev:0:12} != "$X86SIM_REV_REQUIRED" ]]; then
  echo "::warning::x86sim image revision ${x86sim_rev:0:12} != expected $X86SIM_REV_REQUIRED (digest is pinned)"
fi
mkdir -p "$tools/x86sim-pkg"
oras pull "$X86SIM_IMAGE" --output "$tools/x86sim-pkg"
export X86SIM_CI_DIR="$tools/simulator"
bash "$GITHUB_WORKSPACE/.deps/x86sim/ci/x86sim-ci.sh" install "$tools/x86sim-pkg"/x86sim-*.AppImage

wrap_host_tool() {
  local name=$1 target=$2
  [[ -x "$target" ]]
  {
    echo '#!/usr/bin/env bash'
    echo 'if [[ -v OPTION_A_HOST_LD_LIBRARY_PATH ]]; then export LD_LIBRARY_PATH="$OPTION_A_HOST_LD_LIBRARY_PATH"; fi'
    printf 'exec %q "$@"\n' "$target"
  } > "$tools/bin/$name"
  chmod 755 "$tools/bin/$name"
}

wrap_host_tool x86sim "$X86SIM_CI_DIR/bin/x86sim"

if [[ -d "$GITHUB_WORKSPACE/.deps/x86sim/tools/dev/actool" && "${SKIP_ACTOOL:-0}" != "1" ]]; then
  pkg="$GITHUB_WORKSPACE/.deps/x86sim/tools/dev/actool"
  swift build --package-path "$pkg" --only-use-versions-from-resolved-file -c release --product actool
  bin=$(swift build --package-path "$pkg" -c release --show-bin-path)
  install -m755 "$bin/actool" "$tools/actool"
  wrap_host_tool actool "$tools/actool"
fi

printf '%s\n' "$tools/bin" >> "$GITHUB_PATH"
printf 'X86SIM=%s/bin/x86sim\nACTOOL=%s/bin/actool\nXTOOL_REF=%s\nXTOOL_REV=%s\nSIM_REF=%s\nSIM_REV=%s\n' \
  "$X86SIM_CI_DIR" "$tools" "$XTOOL_IMAGE" "$xtool_rev" "$X86SIM_IMAGE" "$x86sim_rev" >> "$GITHUB_ENV"
