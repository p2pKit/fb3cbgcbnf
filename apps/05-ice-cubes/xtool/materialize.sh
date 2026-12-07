#!/usr/bin/env bash
# Materialise the EXPERIMENTAL external xtool manifest (Route B) into an Ice Cubes checkout.
#
# Usage:
#   ./materialize.sh <app-checkout-dir> [--force-dirty]
#
# What it does (and nothing else):
#   1. verifies the checkout is at the pinned commit (or prints the SHA it found and refuses),
#   2. refuses if the tree is dirty (unless --force-dirty), or if a Package.swift / xtool.yml
#      already exists at the checkout root,
#   3. copies `Package.swift.template` -> <checkout>/Package.swift
#             `xtool.yml.template`   -> <checkout>/xtool.yml
#   4. writes the build-configuration files the *unmodified* project cannot build without
#      (see ../BUILD-ANALYSIS.md §1.3): IceCubesApp.xcconfig (git-ignored upstream).
#
# It NEVER edits application sources, never writes outside <app-checkout-dir>, never touches
# /tmp (uses a directory beside the checkout), and never pushes anywhere.
set -euo pipefail

PINNED_COMMIT=98098b9c4b5928f89f338203193c2bf40ab7f38c
TEMPLATE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

die() { printf 'materialize: %s\n' "$*" >&2; exit 1; }

[[ $# -ge 1 ]] || die "usage: materialize.sh <app-checkout-dir> [--force-dirty]"
APP_DIR=$1
FORCE_DIRTY=${2:-}
[[ -d "$APP_DIR/.git" ]] || die "not a git checkout: $APP_DIR"
APP_DIR=$(cd "$APP_DIR" && pwd)

sha=$(git -C "$APP_DIR" rev-parse HEAD)
[[ "$sha" == "$PINNED_COMMIT" ]] || die "checkout is at $sha, pinned is $PINNED_COMMIT"

if [[ "$FORCE_DIRTY" != "--force-dirty" && -n "$(git -C "$APP_DIR" status --porcelain)" ]]; then
  die "working tree is dirty; refusing to add manifest files (use --force-dirty to override)"
fi

for f in Package.swift xtool.yml; do
  [[ ! -e "$APP_DIR/$f" ]] || die "$f already exists at the checkout root; refusing to overwrite"
done

install -m 0644 "$TEMPLATE_DIR/Package.swift.template" "$APP_DIR/Package.swift"
install -m 0644 "$TEMPLATE_DIR/xtool.yml.template" "$APP_DIR/xtool.yml"

# §1.3: both project configurations point at a git-ignored base xcconfig. Without it every
# extension target has an unresolved $(BUNDLE_ID_PREFIX)/$(DEVELOPMENT_TEAM). This file is
# harness input, not an app source change; it is the tracked `IceCubesApp.xcconfig.template`
# with qualification values.
if [[ ! -e "$APP_DIR/IceCubesApp.xcconfig" ]]; then
  cat > "$APP_DIR/IceCubesApp.xcconfig" <<'XCCONFIG'
DEVELOPMENT_TEAM = QUALIFY00
BUNDLE_ID_PREFIX = com.example.icecubes.qualification
XCCONFIG
fi

cat > "$APP_DIR/.qualification-manifest.txt" <<EOF
route=external-xtool-manifest
fidelity=REDUCED-FIDELITY
app_commit=$PINNED_COMMIT
xtool=4af76c8807293861beb9fe948b781477ec3d35bf
generated=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

printf 'materialize: manifest installed in %s (REDUCED-FIDELITY)\n' "$APP_DIR" >&2
