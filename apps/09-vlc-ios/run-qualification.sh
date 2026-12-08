#!/usr/bin/env bash
# =============================================================================
# VLC for iOS — Phase B empirical qualification entry point.
#
# Runs INSIDE ios-linux/ios-linux-qualification :: campaign-14app-runner.yml, after that
# workflow has provisioned (and hidden the credentials for):
#   xtool 4af76c88, x86sim 0b82626e6, actool, ui-test-actions eb4aa111,
#   decrypted Xcode 27.2 / 27B52 slim SDK installed as darwin.artifactbundle.
#
# Exported by the runner (see BASELINE.md): CAMPAIGN_DIR APP_DIR EVIDENCE_DIR WORK_DIR
#   XTOOL_BIN X86SIM_BIN ACTOOL_BIN UITA_DIR SDKROOT_SIM SDKROOT_IOS SWIFT_SDK_BUNDLE
#   XCODE_APP_DIR LLVM_HOME KOTLIN_LINUX_APPLE QUAL_PHASE QUAL_MODE
#
# Nothing here touches p2pKit/fb3cbgcbnf or vlc-ios sources: the app is cloned into
# $WORK_DIR and every build attempt happens on that disposable copy.
#
# Probes (all read-only w.r.t. the application):
#   A  prebuilt VLCKit.xcframework + ObjC/Swift + actool through xtool.yml v2
#   B  schema semantics: unknown keys, prefix header, script phase, extension embedding
#   C  SwiftPM path: remote dynamic binaryTarget, with and without explicit resolve
#   D  .xib resource handling on the only resource-compile field
# =============================================================================
set -uo pipefail

PHASE="${QUAL_PHASE:-build}"
PROBES="${QUAL_PROBES:-0}"   # probe suite proven in earlier runs; off by default to save RAM/time
MODE="${QUAL_MODE:-1x}"
APP_PIN="7d44018ecc91962a4a46e0cdc0703bfe518b7ce5"
VLCKIT_ZIP_URL="https://download.videolan.org/cocoapods/unstable/VLCKit-4.0-20261203-1741.zip"

EV="${EVIDENCE_DIR:?EVIDENCE_DIR not set}"
WK="${WORK_DIR:?WORK_DIR not set}"
APP="${APP_DIR:?APP_DIR not set}"
XTOOL="${XTOOL_BIN:-$(command -v xtool || true)}"
mkdir -p "$EV"/{logs,meta,probe,app}

say() { printf '\n=== %s ===\n' "$*"; }

# =============================================================================
# Diagnostic-only mode (selected by the presence of .diag-mode in this directory).
# Dumps the AppIntents SDK declarations and a macro-expansion repro; runs no build.
# =============================================================================
if [[ -f "$APP/.diag-mode" ]]; then
  D="$EV/diag"; mkdir -p "$D"
  say "DIAG: AppIntents interface + macro expansion ground truth"

  IF_DIR="$SDKROOT_SIM/System/Library/Frameworks/AppIntents.framework/Modules/AppIntents.swiftmodule"
  IF=$(find "$IF_DIR" -name "*arm64-apple-ios-simulator.swiftinterface" 2>/dev/null | head -1)
  [[ -z "$IF" ]] && IF=$(find "$IF_DIR" -name "*.swiftinterface" 2>/dev/null | head -1)
  echo "interface=$IF" | tee "$D/00-interface-path.txt"
  ls -l "$IF_DIR" 2>&1 | tee -a "$D/00-interface-path.txt"

  dump_decl() { # dump_decl <pattern> <outfile>
    local pat=$1 out=$2
    {
      echo "##### pattern: $pat"
      local lines
      lines=$(grep -n -- "$pat" "$IF" 2>/dev/null | cut -d: -f1 | head -6)
      if [[ -z "$lines" ]]; then echo "(not found)"; return; fi
      for n in $lines; do
        local start=$(( n > 12 ? n - 12 : 1 ))
        local end=$(( n + 14 ))
        echo "----- around line $n -----"
        sed -n "${start},${end}p" "$IF"
      done
    } >> "$out" 2>&1
  }

  : > "$D/01-interface-decls.txt"
  for pat in "macro AppEntity" "protocol AppEntity" "protocol AppValue" "protocol TransientAppEntity" \
             "protocol IndexedEntity" "protocol AssistantSchemaEntity" "struct EntityProperty" \
             "class EntityProperty" "protocol _IntentValue" "protocol _IntentValueRepresentable" \
             "macro AppEnum" "protocol AppUnionValue"; do
    dump_decl "$pat" "$D/01-interface-decls.txt"
  done
  wc -l "$D/01-interface-decls.txt"
  head -40 "$D/01-interface-decls.txt"

  # ---- standalone repro of the two failing entities -------------------------
  R="$D/repro"; mkdir -p "$R"
  cat > "$R/Repro.swift" <<'SWIFT'
import AppIntents

@available(iOS 27, *)
struct ArtistQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [ArtistEntity] { [] }
}

@available(iOS 27, *)
struct AlbumQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [AlbumEntity] { [] }
}

@available(iOS 27, *)
struct SongQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [SongEntity] { [] }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.artist)
struct ArtistEntity {
    static var defaultQuery = ArtistQuery()
    let id: Int
    var name: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(name: String) {
        self.id = name.hashValue
        self.name = name
    }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.album)
struct AlbumEntity {
    static var defaultQuery = AlbumQuery()
    let id: Int
    var title: String
    var artists: [ArtistEntity]
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(title: String) {
        self.id = title.hashValue
        self.title = title
        self.artists = []
    }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.song)
struct SongEntity {
    static var defaultQuery = SongQuery()
    let id: Int
    var title: String
    var artists: [ArtistEntity]
    var album: AlbumEntity?
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }

    init(title: String) {
        self.id = title.hashValue
        self.title = title
        self.artists = []
        self.album = nil
    }
}
SWIFT

  SWIFTC=/usr/share/swift/usr/bin/swiftc
  SWIFT_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
  CLANG_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang"
  PLUGIN="${SWIFT_SDK_BUNDLE:-}/OpenAppleMacrosServer#AppIntentsMacros"
  {
    echo "swiftc=$SWIFTC"; "$SWIFTC" --version 2>&1 | head -3
    echo "swift_rd=$SWIFT_RD"; ls -d "$SWIFT_RD" 2>&1 | head -2
    echo "clang_rd=$CLANG_RD"; ls -d "$CLANG_RD" 2>&1 | head -2
    echo "plugin=$PLUGIN"; ls -l "${PLUGIN%%#*}" 2>&1 | head -2
    echo "sdk=$SDKROOT_SIM"
  } 2>&1 | tee "$D/02-toolchain.txt"

  timeout 300 "$SWIFTC" -typecheck \
    -sdk "$SDKROOT_SIM" \
    -target arm64-apple-ios15.0-simulator \
    -swift-version 5 \
    -module-name Repro \
    -resource-dir "$SWIFT_RD" \
    -Xcc -resource-dir -Xcc "$CLANG_RD" \
    -load-plugin-executable "$PLUGIN" \
    -Xfrontend -dump-macro-expansions \
    -diagnostic-style llvm \
    "$R/Repro.swift" > "$D/03-repro-typecheck.log" 2>&1
  echo "repro_rc=$?" | tee -a "$D/03-repro-typecheck.log"
  wc -l "$D/03-repro-typecheck.log"
  grep -nE "error|warning" "$D/03-repro-typecheck.log" | head -20 || true
  echo "--- expansions mentioning _IntentValue or EntityProperty ---"
  grep -n -B3 -A6 "_IntentValue\|EntityProperty" "$D/03-repro-typecheck.log" | head -60 || true

  # ---------------- Round 4: closest-possible repro + bisect ------------------
  say "DIAG round 4: MediaIntents + UnionValue + VLC ordering"
  D4="$D/round4"; mkdir -p "$D4"

  {
    echo "=== MediaIntents / cross-import overlays in the SDK ==="
    find "$SDKROOT_SIM/System/Library/Frameworks" -maxdepth 1 -iname "*MediaIntents*" 2>/dev/null
    find "$SDKROOT_SIM/System/Library/Frameworks" -maxdepth 4 -iname "*_MediaIntents_*" 2>/dev/null | head -10
    for f in $(find "$SDKROOT_SIM/System/Library/Frameworks" -path "*MediaIntents*" -name "*.swiftinterface" 2>/dev/null | head -3); do
      echo "----- $f"
      echo "macro AppEntity: $(grep -c 'macro AppEntity' "$f")"
      echo "EntityProperty: $(grep -c 'EntityProperty' "$f")"
      echo "_IntentValue: $(grep -c '_IntentValue' "$f")"
      echo "audio schema refs: $(grep -c 'audio' "$f")"
      grep -m3 -n "macro \|protocol AppEntity" "$f" | cut -c1-220
    done
  } 2>&1 | tee "$D4/00-mediaintents.txt"

  cat > "$D4/Repro4.swift" <<'SWIFT'
import AppIntents
import MediaIntents

@available(iOS 27, *)
@UnionValue
enum AudioItem {
    case song(SongEntity)
    case album(AlbumEntity)
    case artist(ArtistEntity)
}

@available(iOS 27, *)
@AppEntity(schema: .audio.song)
struct SongEntity: IndexedEntity {
    static let defaultQuery = SongEntityQuery()
    let id: Int
    @Property(indexingKey: \.title) var title: String
    var artists: [ArtistEntity]
    var album: AlbumEntity?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(title: String) {
        self.id = title.hashValue
        self.title = title
        self.artists = []
        self.album = nil
    }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.album)
struct AlbumEntity {
    static let defaultQuery = AlbumEntityQuery()
    let id: Int
    var title: String
    var artists: [ArtistEntity]
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(title)") }
    init(title: String) {
        self.id = title.hashValue
        self.title = title
        self.artists = []
    }
}

@available(iOS 27, *)
@AppEntity(schema: .audio.artist)
struct ArtistEntity {
    static let defaultQuery = ArtistEntityQuery()
    let id: Int
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    init(name: String) {
        self.id = name.hashValue
        self.name = name
    }
}

@available(iOS 27, *)
struct SongEntityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [SongEntity] { [] }
}
@available(iOS 27, *)
struct AlbumEntityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [AlbumEntity] { [] }
}
@available(iOS 27, *)
struct ArtistEntityQuery: EntityQuery {
    func entities(for identifiers: [Int]) async throws -> [ArtistEntity] { [] }
}
SWIFT

  # variants: (a) no MediaIntents, (b) no UnionValue enum, (c) reversed order
  sed '/^import MediaIntents$/d' "$D4/Repro4.swift" > "$D4/Repro4_nomedia.swift"
  awk 'BEGIN{skip=0} /^@UnionValue$/{skip=1; next} skip==1 && /^enum AudioItem/{skip=2; next} skip==2 && /^\}$/{skip=0; next} skip==0{print}' \
    "$D4/Repro4.swift" > "$D4/Repro4_nounion.swift"
  python3 - "$D4/Repro4.swift" "$D4/Repro4_order.swift" <<'PYORD'
import sys
src, dst = sys.argv[1:3]
text = open(src).read()
# move the ArtistEntity block (declared last) above SongEntity
marker_song = "@available(iOS 27, *)\n@AppEntity(schema: .audio.song)"
marker_artist = "@available(iOS 27, *)\n@AppEntity(schema: .audio.artist)"
i_song = text.index(marker_song); i_album = text.index("@available(iOS 27, *)\n@AppEntity(schema: .audio.album)")
i_artist = text.index(marker_artist)
head = text[:i_song]
song = text[i_song:i_album]
album = text[i_album:i_artist]
artist = text[i_artist:]
# artist block includes trailing queries; keep queries separate by splitting at first "struct SongEntityQuery"
q = artist.find("@available(iOS 27, *)\nstruct SongEntityQuery")
artist_decl, queries = (artist[:q], artist[q:]) if q > 0 else (artist, "")
open(dst, "w").write(head + artist_decl + album + song + queries)
PYORD

  SWIFTC=/usr/share/swift/usr/bin/swiftc
  SWIFT_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
  CLANG_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang"
  PLUGIN="${SWIFT_SDK_BUNDLE:-}/OpenAppleMacrosServer#AppIntentsMacros"

  run_variant() { # run_variant <name> <file> <extra args...>
    local name=$1 file=$2; shift 2
    timeout 300 "$SWIFTC" -typecheck \
      -sdk "$SDKROOT_SIM" -target arm64-apple-ios15.0-simulator -swift-version 5 \
      -module-name Repro4 -resource-dir "$SWIFT_RD" \
      -Xcc -resource-dir -Xcc "$CLANG_RD" \
      -load-plugin-executable "$PLUGIN" \
      -Xfrontend -enable-cross-import-overlays \
      -Xfrontend -dump-macro-expansions \
      "$@" "$file" > "$D4/$name.log" 2>&1
    echo "$name rc=$? errors=$(grep -c ': error:' "$D4/$name.log")"
  }

  {
    run_variant v1_full            "$D4/Repro4.swift"
    run_variant v1_emit_module     "$D4/Repro4.swift" -emit-module -emit-module-path "$D4/Repro4.swiftmodule" -Xfrontend -experimental-skip-non-inlinable-function-bodies-without-types
    run_variant v2_no_mediaimport  "$D4/Repro4_nomedia.swift"
    run_variant v3_no_unionvalue   "$D4/Repro4_nounion.swift"
    run_variant v4_artist_first    "$D4/Repro4_order.swift"
  } 2>&1 | tee "$D4/01-matrix.txt"

  echo "--- v1 error lines ---"; grep -E ": error:" "$D4/v1_full.log" | head -8 || true
  echo "--- expansions mentioning _IntentValue/EntityProperty (v1) ---"
  grep -n -B2 -A6 "_IntentValue\|EntityProperty" "$D4/v1_full.log" | head -40 || true


  # ---------------- Round 5: micro-bisect (no macro rebuild) ------------------
  say "DIAG round 5: T1-T5 union/entity conformance bisect"
  D5="$D/round5"; mkdir -p "$D5"
  {
    echo "=== protocol AppUnionValue ==="
    grep -n -A12 "public protocol AppUnionValue" "$IF" | head -30
    echo "=== protocol AppUnionValueCasesProviding ==="
    grep -n -A12 "protocol AppUnionValueCasesProviding" "$IF" | head -30
  } 2>&1 | tee "$D5/00-union-protocols.txt"
  SWIFTC=/usr/share/swift/usr/bin/swiftc
  SWIFT_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift"
  CLANG_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang"
  PLUGIN="${SWIFT_SDK_BUNDLE:-}/OpenAppleMacrosServer#AppIntentsMacros"
  python3 "$APP/scripts/diag-round5-gen.py" "$D4/Repro4.swift" "$D5"
  run5() {
    timeout 300 "$SWIFTC" -typecheck -sdk "$SDKROOT_SIM" -target arm64-apple-ios15.0-simulator \
      -swift-version 5 -module-name Repro5 -resource-dir "$SWIFT_RD" \
      -Xcc -resource-dir -Xcc "$CLANG_RD" -load-plugin-executable "$PLUGIN" \
      -Xfrontend -enable-cross-import-overlays \
      "$D5/$1.swift" > "$D5/$1.log" 2>&1
    echo "$1 rc=$? errors=$(grep -c ': error:' "$D5/$1.log")"
  }
  {
    for f in T1_inline_union T2a_ivr_only T2b_union_only T2c_empty_body T2d_no_cases \
             T4_two_extensions T3_manual_entity_ext T3b_manual_property T5_no_available; do
      run5 "$f"
    done
  } 2>&1 | tee "$D5/01-matrix.txt"
  echo "--- T1 first errors ---"; grep -E ": error:" "$D5/T1_inline_union.log" | head -4
  echo "--- T3b first errors ---"; grep -E ": error:" "$D5/T3b_manual_property.log" | head -4


  # ---------------- Round 6: source-level simulation of AppEntityMacro changes -------
  say "DIAG round 6: R6a-R6f (both macros live)"
  D6="$D/round6"; mkdir -p "$D6"
  python3 "$APP/scripts/diag-round6-gen.py" "$D4/Repro4.swift" "$D6"

  run6() {
    timeout 300 "$SWIFTC" -typecheck -sdk "$SDKROOT_SIM" -target arm64-apple-ios15.0-simulator \
      -swift-version 5 -module-name Repro6 -resource-dir "$SWIFT_RD" \
      -Xcc -resource-dir -Xcc "$CLANG_RD" -load-plugin-executable "$PLUGIN" \
      -Xfrontend -enable-cross-import-overlays -Xfrontend -dump-macro-expansions \
      "$D6/$1.swift" > "$D6/$1.log" 2>&1
    local rc=$?
    local errs ep
    errs=$(grep -c ': error:' "$D6/$1.log")
    ep=$(grep -c 'EntityProperty.*_IntentValue' "$D6/$1.log")
    echo "$1 rc=$rc errors=$errs entityproperty_intentvalue=$ep"
  }

  for f in R6a_at_property R6b_explicit_ep R6c_no_ep_on_entity_refs \
           R6d_no_ep_anywhere R6e_sendable_only R6f_property_only_on_refs; do
    run6 "$f"
  done 2>&1 | tee "$D6/01-matrix.txt"

  echo "--- R6d errors (if any) ---"; grep -E ': error:' "$D6/R6d_no_ep_anywhere.log" | head -6
  echo "--- R6e errors (if any) ---"; grep -E ': error:' "$D6/R6e_sendable_only.log" | head -6

  # VLC source scan: does anything touch $artists / $album / $title / $name or these entities?
  say "DIAG round 6b: VLC projected-value / entity usage scan"
  VLC="$WK/vlc-ios"
  if [[ ! -d "$VLC/.git" ]]; then
    git init -q "$VLC" 2>/dev/null || true
    ( cd "$VLC" && git remote add origin https://github.com/videolan/vlc-ios.git 2>/dev/null || true
      git fetch -q --depth 1 origin "$APP_PIN" && git checkout -q FETCH_HEAD ) 2>&1 | tail -2
  fi
  {
    echo "=== entity type references ==="
    for t in SongEntity AlbumEntity ArtistEntity AudioItem PlaylistOwner; do
      echo "$t: $(grep -rl "\b$t\b" "$VLC/Sources" --include=*.swift 2>/dev/null | wc -l) files"
    done
    echo "=== projected values (\$artists/\$album/\$title/\$name) ==="
    grep -rnE '\$artists|\$album\b|\$title\b|\$name\b' "$VLC/Sources" --include=*.swift 2>/dev/null | head -20 || echo "none"
    echo "=== @Property / @EntityProperty in the app ==="
    grep -rn "@Property\|@EntityProperty" "$VLC/Sources" --include=*.swift 2>/dev/null | head -20 || echo "none"
  } 2>&1 | tee "$D6/02-vlc-usage.txt"

  say "DIAG done: see $D/"
  exit 0
fi


pick_scratch() { # first writable location with room for the 1 GB VLCKit artifact
  local candidate
  for candidate in /mnt/vlc-qual-09 "$WK/big"; do
    mkdir -p "$candidate" 2>/dev/null || continue
    if touch "$candidate/.writable" 2>/dev/null; then
      rm -f "$candidate/.writable"
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  printf '%s\n' "$WK"
}

measure() { # measure <name> <workdir> -- command...
  local name=$1 dir=$2; shift 3
  python3 "$APP/scripts/measure-exec.py" "$EV/logs/$name.log" "$EV/meta/$name.json" \
    "$dir" -- "$@"
}

rc_of() {
  python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["returncode"])' \
    "$EV/meta/$1.json" 2>/dev/null || echo 1
}

record() { # record <json-key> <value>
  python3 - "$EV/meta/facts.json" "$1" "$2" <<'PY'
import json, os, sys
path, key, value = sys.argv[1:4]
data = json.load(open(path)) if os.path.exists(path) else {}
data[key] = value
json.dump(data, open(path, "w"), indent=2)
PY
}

# =============================================================================
say "0. environment"
# =============================================================================
BIG=$(pick_scratch)
{
  date -u; uname -a; nproc; free -h; df -h / 2>/dev/null
  echo "QUAL_PHASE=$PHASE QUAL_MODE=$MODE"
  echo "XTOOL_BIN=${XTOOL:-unset} X86SIM_BIN=${X86SIM_BIN:-unset} ACTOOL_BIN=${ACTOOL_BIN:-unset}"
  echo "SDKROOT_SIM=${SDKROOT_SIM:-unset}"
  echo "SDKROOT_IOS=${SDKROOT_IOS:-unset}"
  echo "SWIFT_SDK_BUNDLE=${SWIFT_SDK_BUNDLE:-unset}"
  echo "UITA_DIR=${UITA_DIR:-unset} LLVM_HOME=${LLVM_HOME:-unset}"
  echo "scratch=$BIG"
} 2>&1 | tee "$EV/logs/00-environment.log"
record scratch_dir "$BIG"

# =============================================================================
say "1. toolchain verification"
# =============================================================================
{
  echo "--- xtool ---"; "$XTOOL" --version 2>&1 || echo "xtool --version failed"
  echo "--- swift ---"; swift --version 2>&1 || true
  echo "--- clang ---"; "${LLVM_HOME:-/usr/lib/llvm-20}/bin/clang" --version 2>&1 | head -3 || true
  echo "--- ld64.lld ---"; "${LLVM_HOME:-/usr/lib/llvm-20}/bin/ld64.lld" --version 2>&1 | head -2 || true
  echo "--- sdk roots ---"
  ls -d "$SDKROOT_SIM" "$SDKROOT_IOS" 2>&1
  ls "$SDKROOT_SIM" 2>&1 | head -10
  echo "--- actool ---"; "${ACTOOL_BIN:-actool}" --version 2>&1 | head -6 || true
  echo "--- x86sim identity ---"; "${X86SIM_BIN:-x86sim}" dev status --json 2>&1 | head -40 || true
  echo "--- x86sim binary ---"; ls -l "${X86SIM_BIN:-/nonexistent}" 2>&1 || true
  echo "--- ibtool wrapper identity ---"
  ib="${SDKROOT_SIM%/SDKs/*}/../usr/bin/ibtool"
  ls -l "$ib" 2>&1 || true
  head -c 400 "$ib" 2>/dev/null | strings | head -6 || true
  echo "--- ibtool ---"; "${X86SIM_BIN:-x86sim}" tool ibtool --version 2>&1 | head -6 || true
  echo "--- xcodebuild ---"; command -v xcodebuild || echo "xcodebuild: ABSENT"
} 2>&1 | tee "$EV/logs/01-toolchain.log"

grep -q 'xcodebuild: ABSENT' "$EV/logs/01-toolchain.log" \
  && record xcodebuild_available false || record xcodebuild_available true
record sdkroot_sim "${SDKROOT_SIM:-unset}"

# =============================================================================
say "2. pinned application checkout (read-only clone)"
# =============================================================================
mkdir -p "$WK"
if [[ ! -d "$WK/vlc-ios/.git" ]]; then
  (
    set -e
    git init -q "$WK/vlc-ios"
    cd "$WK/vlc-ios"
    git remote add origin https://github.com/videolan/vlc-ios.git
    if ! git fetch -q --depth 1 origin "$APP_PIN"; then
      echo "shallow SHA fetch refused; falling back to full fetch"
      git fetch -q origin '+refs/heads/*:refs/remotes/origin/*'
    fi
    git checkout -q "$APP_PIN" 2>/dev/null || git checkout -q FETCH_HEAD
    test "$(git rev-parse HEAD)" = "$APP_PIN"
  ) 2>&1 | tee "$EV/logs/02-clone.log"
fi
HEAD_SHA=$(git -C "$WK/vlc-ios" rev-parse HEAD 2>/dev/null || echo unknown)
record app_head "$HEAD_SHA"
{
  echo "head=$HEAD_SHA"; echo "expected=$APP_PIN"
  git -C "$WK/vlc-ios" log --oneline -1
  echo "swift=$(git -C "$WK/vlc-ios" ls-files '*.swift' | wc -l) objc=$(git -C "$WK/vlc-ios" ls-files '*.m' | wc -l) xib=$(git -C "$WK/vlc-ios" ls-files '*.xib' | wc -l) strings=$(git -C "$WK/vlc-ios" ls-files '*.strings' | wc -l)"
  echo "Package.swift present: $(test -f "$WK/vlc-ios/Package.swift" && echo yes || echo no)"
  echo "workspace: $(test -f "$WK/vlc-ios/VLC.xcworkspace/contents.xcworkspacedata" && echo yes || echo no)"
  echo "podfile: $(test -f "$WK/vlc-ios/Podfile" && echo yes || echo no)"
  du -sh "$WK/vlc-ios"
} 2>&1 | tee "$EV/logs/02-clone-summary.log"

# =============================================================================
say "3. real attempt: xtool SwiftPM entry point on the application"
# =============================================================================
measure 03-app-xtool-build "$WK/vlc-ios" -- "$XTOOL" dev build 2>&1 \
  | tee "$EV/logs/03-app-xtool-build.console.log"
record app_xtool_build_rc "$(rc_of 03-app-xtool-build)"

# =============================================================================
say "4. real attempt: CocoaPods dependency resolution (1.16.2, as pinned in Podfile.lock)"
# =============================================================================
COCOA_LOG="$EV/logs/04-cocoapods.log"
{
  echo "ruby: $(ruby --version 2>&1)"
  echo "--- gem install (user install, no sudo) ---"
  gem install --user-install --no-document cocoapods -v 1.16.2 2>&1
  GEM_BIN="$(ruby -e 'print Gem.user_dir')/bin"
  export PATH="$GEM_BIN:$PATH"
  echo "PATH gem bin: $GEM_BIN"
  pod --version 2>&1 || echo "pod still unavailable"
} >"$COCOA_LOG" 2>&1

if command -v pod >/dev/null 2>&1 && pod --version >/dev/null 2>&1; then
  rm -rf "$WK/vlc-pods"
  cp -a "$WK/vlc-ios" "$WK/vlc-pods"
  rm -rf "$WK/vlc-pods/.git"
  measure 04-pod-install "$WK/vlc-pods" -- pod install 2>&1 | tee -a "$COCOA_LOG"
  POD_RC=$(rc_of 04-pod-install)
  {
    echo "pod_install_rc=$POD_RC"
    echo "Pods dir: $(test -d "$WK/vlc-pods/Pods" && echo created || echo absent)"
    echo "Pods.xcodeproj: $(test -f "$WK/vlc-pods/Pods/Pods.xcodeproj/project.pbxproj" && echo created || echo absent)"
    echo "Pods targets: $(grep -c 'PBXNativeTarget' "$WK/vlc-pods/Pods/Pods.xcodeproj/project.pbxproj" 2>/dev/null || echo 0)"
  } | tee -a "$COCOA_LOG"
  record cocoapods_rc "$POD_RC"
else
  record cocoapods_rc "pod-unavailable"
fi

# =============================================================================
say "5-9. probe suite (set QUAL_PROBES=1 to run)"
# =============================================================================
if [[ "$PROBES" == "1" ]]; then
# =============================================================================
say "5. real attempt: SwiftPM resolution of the application's binary dependency"
# =============================================================================
PKG="$BIG/swiftpm-probe"
rm -rf "$PKG"
mkdir -p "$PKG/Sources/Probe"
cat > "$PKG/Package.swift" <<'SWIFT'
// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Probe",
    platforms: [.iOS(.v15)],
    products: [.library(name: "Probe", targets: ["Probe"])],
    dependencies: [
        .package(url: "https://code.videolan.org/videolan/VLCKit.git", exact: "4.0.0-a27"),
    ],
    targets: [
        .target(name: "Probe", dependencies: [.product(name: "VLCKit", package: "VLCKit")]),
    ]
)
SWIFT
printf 'import VLCKit\npublic func probe() -> String { String(describing: VLCMedia.self) }\n' \
  > "$PKG/Sources/Probe/Probe.swift"

mkdir -p "$BIG/home"
measure 05-swiftpm-resolve "$PKG" -- env HOME="$BIG/home" swift package resolve 2>&1 \
  | tee "$EV/logs/05-swiftpm-resolve.console.log"
RESOLVE_RC=$(rc_of 05-swiftpm-resolve)
record swiftpm_resolve_rc "$RESOLVE_RC"

{
  echo "resolve_rc=$RESOLVE_RC"
  du -sh "$PKG/.build" 2>/dev/null || true
  echo "--- artifact layout produced by SwiftPM for the binaryTarget ---"
  find "$PKG/.build/artifacts" -maxdepth 3 2>/dev/null | head -12
  echo "--- what xtool consumes at plan time (show-dependencies) ---"
  ( cd "$PKG" && env HOME="$BIG/home" swift package show-dependencies --format json 2>&1 | head -30 )
  echo "--- dependency package manifest (VLCKit) ---"
  VLCKIT_CHECKOUT=$(find "$PKG/.build/checkouts" -maxdepth 2 -name "Package.swift" 2>/dev/null | head -1)
  echo "checkout=$VLCKIT_CHECKOUT"
  [[ -n "$VLCKIT_CHECKOUT" ]] && sed -n '1,25p' "$VLCKIT_CHECKOUT"
} 2>&1 | tee "$EV/logs/05-swiftpm-shape.log"

# =============================================================================
say "6. probe A: prebuilt VLCKit .xcframework + ObjC/Swift + actool via xtool.yml v2"
# =============================================================================
XCF=$(find "$PKG/.build/artifacts" -maxdepth 3 -name "VLCKit.xcframework" -type d 2>/dev/null | head -1)
if [[ -z "${XCF:-}" ]]; then
  say "6a. extracting the iOS-simulator slice from the pinned artifact"
  mkdir -p "$BIG/xcf"
  curl -fL --retry 3 -o "$BIG/VLCKit.zip" "$VLCKIT_ZIP_URL" 2>&1 | tail -2
  unzip -q "$BIG/VLCKit.zip" 'VLCKit.xcframework/Info.plist' \
    'VLCKit.xcframework/ios-arm64_x86_64-simulator/*' -d "$BIG/xcf" 2>&1 | tail -3
  rm -f "$BIG/VLCKit.zip"
  XCF="$BIG/xcf/VLCKit.xcframework"
fi
record vlckit_xcframework "${XCF:-absent}"
{
  du -sh "${XCF:-/nonexistent}" 2>/dev/null
  find "${XCF:-/nonexistent}" -maxdepth 3 -name "VLCKit" -type f -exec ls -l {} \; 2>/dev/null
} 2>&1 | tee "$EV/logs/06-xcframework.log"

PROBE="$WK/probe-a"
rm -rf "$PROBE"
cp -a "$APP/probe/." "$PROBE/" 2>/dev/null
if [[ ! -d "$XCF" ]]; then
  echo "VLCKit xcframework unavailable; probe A skipped" | tee "$EV/logs/06-probe-build.log"
  record probe_build_rc "skipped-no-xcframework"
  record probe_app "absent"
else
  cat > "$PROBE/xtool.yml" <<YAML
# Capability probe (NOT the VLC for iOS application build).
version: 2
orgID: com.example
bundleID: com.example.vlckitprobe
product: VLCKitProbe
infoPath: Probe/Info.plist
host:
  moduleName: VLCKitProbe
  executableName: VLCKitProbe
  sources:
    - Probe/main.m
    - Probe/Probe.swift
  bridgingHeader: Probe/Probe-Bridging-Header.h
  assetCatalogs:
    - Probe/Assets.xcassets
  deploymentTarget: "15.0"
  marketingVersion: "0.1"
  buildVersion: "1"
  swiftLanguageMode: "5"
  linkedFrameworks:
    - UIKit
    - Foundation
frameworks:
  - producer: prebuilt
    name: VLCKit
    module: VLCKit
    linkage: dynamic
    xcframeworkPath: ${XCF}
YAML
  cp "$PROBE/xtool.yml" "$EV/probe/probe-a-xtool.yml"
  measure 06-probe-build "$PROBE" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
    -c debug --receipt "$EV/meta/probe-receipt.json" 2>&1 | tee "$EV/logs/06-probe-build.console.log"
  record probe_build_rc "$(rc_of 06-probe-build)"
  PROBE_APP=$(find "$PROBE/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
  record probe_app "${PROBE_APP:-absent}"
  if [[ -n "${PROBE_APP:-}" ]]; then
    {
      echo "app=$PROBE_APP"; du -sh "$PROBE_APP"
      echo "--- contents ---"; ls "$PROBE_APP"
      echo "--- embedded frameworks ---"; ls "$PROBE_APP/Frameworks" 2>/dev/null || echo "none"
      echo "--- ASTC/asset output ---"; ls -l "$PROBE_APP/Assets.car" 2>/dev/null || echo "none"
      echo "--- executable arch ---"; file "$PROBE_APP/VLCKitProbe"
      echo "--- linked dylibs ---"
      "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$PROBE_APP/VLCKitProbe" 2>/dev/null | head -25
      echo "--- rpaths ---"
      "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --private-headers "$PROBE_APP/VLCKitProbe" 2>/dev/null | grep -A2 LC_RPATH | head -10
    } 2>&1 | tee "$EV/logs/06-probe-app-inspect.log"
  fi
fi

# =============================================================================
say "6b. root-cause experiment: same ObjC probe with the Darwin Clang resource dir forced
#     (CCC_OVERRIDE_OPTIONS is a clang driver diagnostic hook; no source or toolchain change)"
# =============================================================================
DARWIN_CLANG_RD="${SWIFT_SDK_BUNDLE:-}/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang"
record darwin_clang_resource_dir "$DARWIN_CLANG_RD"
CCC_ENV=()
if [[ -d "$DARWIN_CLANG_RD" ]]; then
  CCC_ENV=(env "CCC_OVERRIDE_OPTIONS=+-resource-dir=$DARWIN_CLANG_RD")
fi
{
  echo "candidate=$DARWIN_CLANG_RD"
  ls -d "$DARWIN_CLANG_RD" 2>&1 | head -2
  ls "$DARWIN_CLANG_RD/include" 2>/dev/null | head -5
} 2>&1 | tee "$EV/logs/06b-darwin-clang-rd.log"

PROBE6B="$WK/probe-a-rd"
rm -rf "$PROBE6B"; cp -a "$PROBE" "$PROBE6B" 2>/dev/null
if [[ -d "$DARWIN_CLANG_RD" ]]; then
  # clang's driver hook: "+<arg>" appends a single argument to every clang invocation.
  measure 06b-probe-rd "$PROBE6B" -- env \
    CCC_OVERRIDE_OPTIONS="+-resource-dir=$DARWIN_CLANG_RD" \
    "$XTOOL" dev build --triple arm64-apple-ios-simulator -c debug \
    2>&1 | tee "$EV/logs/06b-probe-rd.console.log"
  RD_RC=$(rc_of 06b-probe-rd)

  PROBE6C="$WK/probe-a-rd-feature"
  rm -rf "$PROBE6C"; cp -a "$PROBE" "$PROBE6C" 2>/dev/null
  measure 06c-probe-rd-feature "$PROBE6C" -- env \
    CCC_OVERRIDE_OPTIONS="+-resource-dir=$DARWIN_CLANG_RD +-fmodule-feature=found_incompatible_headers__check_search_paths" \
    "$XTOOL" dev build --triple arm64-apple-ios-simulator -c debug \
    2>&1 | tee "$EV/logs/06c-probe-rd-feature.console.log"
  RD_FEATURE_RC=$(rc_of 06c-probe-rd-feature)
  APP6C=$(find "$PROBE6C/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
else
  echo "darwin clang resource dir absent; experiment skipped" | tee "$EV/logs/06b-probe-rd.log"
  RD_RC="skipped"
  RD_FEATURE_RC="skipped"
  APP6C="absent"
fi
record probe_rd_feature_rc "$RD_FEATURE_RC"
record probe_rd_feature_app "${APP6C:-absent}"
record probe_rd_rc "$RD_RC"
APP6B=$(find "$PROBE6B/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
record probe_rd_app "${APP6B:-absent}"
{
  echo "probe_with_resource_dir_rc=$RD_RC app=${APP6B:-absent}"
  echo "probe_with_resource_dir_and_module_feature_rc=$RD_FEATURE_RC app=${APP6C:-absent}"
  echo "module feature error still present: $(grep -c 'found_incompatible_headers__check_search_paths' "$EV/logs/06b-probe-rd.log" 2>/dev/null || echo 0)"
  if [[ -n "${APP6B:-}" ]]; then
    ls "$APP6B"; du -sh "$APP6B"
    "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$APP6B/VLCKitProbe" 2>/dev/null | head -20
    echo "embedded frameworks:"; ls "$APP6B/Frameworks" 2>/dev/null || echo none
  fi
} 2>&1 | tee "$EV/logs/06b-probe-rd-summary.log"

# =============================================================================
say "6d. control probe: Swift-only SwiftUI app through the same v2 path"
# =============================================================================
PROBEE="$WK/probe-swift"
rm -rf "$PROBEE"
cp -a "$APP/probe-swift/." "$PROBEE/" 2>/dev/null
cat > "$PROBEE/xtool.yml" <<YAML
# Swift-only control probe for the v2 original-host path.
version: 2
orgID: com.example
bundleID: com.example.swiftprobe
product: SwiftProbe
infoPath: Probe/Info.plist
host:
  moduleName: SwiftProbe
  executableName: SwiftProbe
  sources:
    - Probe/App.swift
  deploymentTarget: "15.0"
  marketingVersion: "0.1"
  buildVersion: "1"
  swiftLanguageMode: "5"
  linkedFrameworks:
    - SwiftUI
    - UIKit
    - Foundation
YAML
cp "$PROBEE/xtool.yml" "$EV/probe/probe-e-xtool.yml"
measure 06d-probe-swift "$PROBEE" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug 2>&1 | tee "$EV/logs/06d-probe-swift.console.log"
SWIFT_RC=$(rc_of 06d-probe-swift)
record probe_swift_rc "$SWIFT_RC"
APPE=$(find "$PROBEE/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
record probe_swift_app "${APPE:-absent}"
{
  echo "swift_only_probe_rc=$SWIFT_RC app=${APPE:-absent}"
  grep -m3 -E "error:|fatal error:" "$EV/logs/06d-probe-swift.log" 2>/dev/null
} 2>&1 | tee "$EV/logs/06d-probe-swift-summary.log"

# =============================================================================
say "6e. verify ios-linux/xtool#38: Info.plist build-setting expansion in the SwiftPM path"
# =============================================================================
PROBEF="$WK/probe-infoplist"
rm -rf "$PROBEF"
cp -a "$APP/probe-infoplist/." "$PROBEF/" 2>/dev/null
measure 06e-macro-build "$PROBEF" -- env HOME="$BIG/home" swift package resolve \
  2>&1 | tail -3 | tee "$EV/logs/06e-macro-resolve.log"
measure 06e-macro-build2 "$PROBEF" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator -c debug \
  2>&1 | tee "$EV/logs/06e-macro-build.console.log"
MACRO_RC=$(rc_of 06e-macro-build2)
record macro_probe_build_rc "$MACRO_RC"
MACRO_APP=$(find "$PROBEF/xtool" -maxdepth 4 -name "*.app" -type d 2>/dev/null | head -1)
record macro_probe_app "${MACRO_APP:-absent}"
{
  echo "macro_probe_build_rc=$MACRO_RC app=${MACRO_APP:-absent}"
  if [[ -n "${MACRO_APP:-}" ]]; then
    echo "--- built Info.plist keys of interest (must be expanded) ---"
    python3 - "$MACRO_APP/Info.plist" <<'PYPL'
import plistlib, sys
p = plistlib.load(open(sys.argv[1], "rb"))
for k in ("CFBundleExecutable", "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
    print(f"{k} = {p.get(k)!r}")
print("unexpanded references:", [k for k, v in p.items() if isinstance(v, str) and "$(" in v])
PYPL
  fi
} 2>&1 | tee "$EV/logs/06e-macro-info.log"

# =============================================================================
say "7. probe B: schema semantics for prefix header, script phase and extension"
# =============================================================================
# A dependency-free probe that FAILS to compile unless a prefix header is applied, writes a
# marker file if a script phase runs, and declares an extension. Each outcome is observable
# in the artifact rather than inferred from log wording.
PROBEB="$WK/probe-b"
rm -rf "$PROBEB"
mkdir -p "$PROBEB/Probe/Assets.xcassets/AccentColor.colorset" "$PROBEB/Probe/Support"
cp "$APP/probe/Probe/Assets.xcassets/Contents.json" "$PROBEB/Probe/Assets.xcassets/Contents.json"
cp "$APP/probe/Probe/Assets.xcassets/AccentColor.colorset/Contents.json" \
  "$PROBEB/Probe/Assets.xcassets/AccentColor.colorset/Contents.json"
cp "$APP/probe/Probe/Info.plist" "$PROBEB/Probe/Info.plist"

cat > "$PROBEB/Probe/Support/Probe-Prefix-Header.pch" <<'PCH'
#ifndef PROBE_PREFIX_HEADER_APPLIED
#define PROBE_PREFIX_HEADER_APPLIED 1
#endif
PCH
cat > "$PROBEB/Probe/hello.m" <<'OBJC'
#import <UIKit/UIKit.h>

// Fails the build unless the prefix header above is force-included into this translation
// unit. This is how VLC for iOS's Sources/Headers/VLC-iOS-Prefix-Header.pch is relied upon.
#ifndef PROBE_PREFIX_HEADER_APPLIED
#error "prefix header was not applied to this translation unit"
#endif

@interface ProbeBAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ProbeBAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options
{
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    UIViewController *controller = [UIViewController new];
    controller.view.backgroundColor = [UIColor systemBackgroundColor];
    self.window.rootViewController = controller;
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[])
{
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([ProbeBAppDelegate class]));
    }
}
OBJC

cat > "$PROBEB/xtool.yml" <<YAML
# Schema expressiveness probe: constructs VLC for iOS needs.
version: 2
orgID: com.example
bundleID: com.example.vlckitprobeb
product: VLCKitProbeB
infoPath: Probe/Info.plist
host:
  moduleName: VLCKitProbeB
  executableName: VLCKitProbeB
  sources:
    - Probe/hello.m
  assetCatalogs:
    - Probe/Assets.xcassets
  deploymentTarget: "15.0"
  marketingVersion: "0.1"
  buildVersion: "1"
  # Not part of the v2 schema: tolerated-and-ignored, or rejected at decode time?
  prefixHeader: Probe/Support/Probe-Prefix-Header.pch
  scriptPhases:
    - name: probe-marker
      script: "touch \$SCRIPT_OUTPUT_FILE_0"
  linkedFrameworks:
    - UIKit
    - Foundation
extensions:
  - product: ProbeShareExtension
    bundleID: com.example.vlckitprobeb.shareextension
    infoPath: Probe/Info.plist
YAML
cp "$PROBEB/xtool.yml" "$EV/probe/probe-b-xtool.yml"
measure 07-probe-b "$PROBEB" -- "${CCC_ENV[@]}" \
  "$XTOOL" dev build --triple arm64-apple-ios-simulator -c debug \
  2>&1 | tee "$EV/logs/07-probe-b.console.log"
PROBEB_RC=$(rc_of 07-probe-b)
record probe_b_rc "$PROBEB_RC"
APPB=$(find "$PROBEB/xtool" -maxdepth 3 -name "*.app" -type d 2>/dev/null | head -1)
record probe_b_app "${APPB:-absent}"
{
  echo "probe_b_build_rc=$PROBEB_RC"
  echo "app=${APPB:-absent}"
  echo "prefix header applied: $(grep -q 'prefix header was not applied' "$EV/logs/07-probe-b.log" && echo NO || echo YES)"
  echo "unknown keys (prefixHeader/scriptPhases) decode: $(grep -qi 'unknown key\|unexpected key\|cannot decode' "$EV/logs/07-probe-b.log" && echo REJECTED || echo TOLERATED)"
  echo "script phase marker executed: $(grep -qi 'probe-marker' "$EV/logs/07-probe-b.log" && echo traced || echo no-trace)"
  echo "nested .appex bundles: $(find "${APPB:-/nonexistent}" -name '*.appex' 2>/dev/null | wc -l)"
  echo "PlugIns dir: $(test -d "${APPB:-/nonexistent}/PlugIns" && echo present || echo absent)"
} 2>&1 | tee "$EV/logs/07-probe-b-summary.log"

# =============================================================================
say "8. probe C: SwiftPM path with a remote dynamic binaryTarget (VLCKit)"
# =============================================================================
PROBEC="$WK/probe-spm"
rm -rf "$PROBEC"
cp -a "$APP/probe-swiftpm/." "$PROBEC/" 2>/dev/null

measure 08-spm-noresolve "$PROBEC" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug 2>&1 | tee "$EV/logs/08-spm-noresolve.console.log"
record probe_spm_noresolve_rc "$(rc_of 08-spm-noresolve)"

measure 08-spm-resolve "$PROBEC" -- env HOME="$BIG/home" swift package resolve \
  2>&1 | tee "$EV/logs/08-spm-resolve.console.log"
record probe_spm_resolve_rc "$(rc_of 08-spm-resolve)"

measure 08-spm-build "$PROBEC" -- "$XTOOL" dev build --triple arm64-apple-ios-simulator \
  -c debug --receipt "$EV/meta/probe-spm-receipt.json" 2>&1 | tee "$EV/logs/08-spm-build.console.log"
record probe_spm_build_rc "$(rc_of 08-spm-build)"
SPM_APP=$(find "$PROBEC/xtool" -maxdepth 4 -name "*.app" -type d 2>/dev/null | head -1)
record probe_spm_app "${SPM_APP:-absent}"
{
  echo "noresolve_rc=$(rc_of 08-spm-noresolve) resolve_rc=$(rc_of 08-spm-resolve) build_rc=$(rc_of 08-spm-build)"
  echo "app=${SPM_APP:-absent}"
  if [[ -n "${SPM_APP:-}" ]]; then
    du -sh "$SPM_APP"
    echo "--- embedded frameworks ---"; ls "$SPM_APP/Frameworks" 2>/dev/null || echo "Frameworks/ ABSENT"
    exe=$(find "$SPM_APP" -maxdepth 1 -type f -perm -u+x | head -1)
    echo "exe=$exe"
    "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$exe" 2>/dev/null | head -20
  fi
  echo "--- generated builder package ---"
  find "$PROBEC/xtool" -maxdepth 4 -name "Package.swift" 2>/dev/null | head -2
  find "$PROBEC/xtool" -maxdepth 5 -name "*.c" -path "*Sources*" 2>/dev/null | head -4
} 2>&1 | tee "$EV/logs/08-spm-inspect.log"

# =============================================================================
say "9. probe D: .xib resource handling"
# =============================================================================
PROBED="$WK/probe-d"
rm -rf "$PROBED"
cp -a "$APP/probe/." "$PROBED/" 2>/dev/null
cat > "$PROBED/xtool.yml" <<YAML
# .xib probe: a valid UIKit XIB handed to the only Interface Builder field the schema has.
version: 2
orgID: com.example
bundleID: com.example.vlckitprobed
product: VLCKitProbeD
infoPath: Probe/Info.plist
host:
  moduleName: VLCKitProbeD
  executableName: VLCKitProbeD
  sources:
    - Probe/main.m
  assetCatalogs:
    - Probe/Assets.xcassets
  storyboards:
    - Probe/ProbeView.xib
  deploymentTarget: "15.0"
  marketingVersion: "0.1"
  buildVersion: "1"
YAML
cp "$PROBED/xtool.yml" "$EV/probe/probe-d-xtool.yml"
measure 09-probe-d "$PROBED" -- "${CCC_ENV[@]}" \
  "$XTOOL" dev build --triple arm64-apple-ios-simulator -c debug \
  2>&1 | tee "$EV/logs/09-probe-d.console.log"
XIB_RC=$(rc_of 09-probe-d)
record probe_xib_rc "$XIB_RC"
{
  echo "xib_build_rc=$XIB_RC"
  echo "error: $(grep -iE 'xib|storyboard|Expected an existing' "$EV/logs/09-probe-d.log" | head -3)"
} 2>&1 | tee "$EV/logs/09-probe-d-summary.log"

else
  echo "probe suite skipped (QUAL_PROBES=0); earlier results remain in REPORT.md" \
    | tee "$EV/logs/05-09-probes-skipped.log"
fi

# =============================================================================
say "12. x86sim Swift Build path: build the real Xcode workspace (the campaign avenue
#     for .xcworkspace/.xcodeproj apps; xtool has no entry point for them)"
# =============================================================================
if [[ -x "${X86SIM_BIN:-}" ]]; then
  {
    echo "x86sim=$X86SIM_BIN"; "$X86SIM_BIN" --version 2>&1 | head -3
    "$X86SIM_BIN" dev --help 2>&1 | head -20
    "$X86SIM_BIN" tool --help 2>&1 | head -20
  } 2>&1 | tee "$EV/logs/12-x86sim-surface.log"

  measure 12a-swiftbuild-setup "$WK" -- "$X86SIM_BIN" dev setup swiftbuild \
    2>&1 | tee "$EV/logs/12a-swiftbuild-setup.console.log"
  SWIFTBUILD_SETUP_RC=$(rc_of 12a-swiftbuild-setup)
  record x86sim_swiftbuild_setup_rc "$SWIFTBUILD_SETUP_RC"

    # CocoaPods workspace: x86sim's pinned toolchain first, then the system pod we installed.
  measure 12b-cocoapods-setup "$WK" -- "$X86SIM_BIN" dev setup cocoapods \
    2>&1 | tee "$EV/logs/12b-cocoapods-setup.console.log"
  record x86sim_cocoapods_setup_rc "$(rc_of 12b-cocoapods-setup)"

  rm -rf "$WK/vlc-build"
  cp -a "$WK/vlc-ios" "$WK/vlc-build"
  rm -rf "$WK/vlc-build/.git"
  measure 12b1-pod-install "$WK/vlc-build" -- "$X86SIM_BIN" dev pod install \
    2>&1 | tee "$EV/logs/12b1-pod-install.console.log"
  PODX_RC=$(rc_of 12b1-pod-install)
  record x86sim_pod_install_rc "$PODX_RC"
  if [[ "$PODX_RC" != "0" ]]; then
    measure 12b2-pod-install-system "$WK/vlc-build" -- pod install \
      2>&1 | tee "$EV/logs/12b2-pod-install-system.console.log"
    record x86sim_pod_install_system_rc "$(rc_of 12b2-pod-install-system)"
  fi
  record pods_xcodeproj "$(test -f "$WK/vlc-build/Pods/Pods.xcodeproj/project.pbxproj" && echo present || echo absent)"

  measure 12c-xcodebuild-list "$WK/vlc-build" -- "$X86SIM_BIN" tool xcodebuild -list \
    -workspace VLC.xcworkspace 2>&1 | tee "$EV/logs/12c-xcodebuild-list.console.log"
  record xcodebuild_list_rc "$(rc_of 12c-xcodebuild-list)"

  {
    export PATH="$HOME/.local/share/x86sim-dev/bin:$PATH"
    echo "xcodebuild shim: $(command -v xcodebuild || echo absent)"
    xcodebuild -version 2>&1 | head -3 || true
  } 2>&1 | tee "$EV/logs/12c2-xcodebuild-shim.log"

  # App-side case sensitivity: the project references Buildsystem/tools/update_strings.py
  # while the repository ships Buildsystem/Tools/. macOS (case-insensitive APFS) tolerates it;
  # Linux does not. This is a disclosed, non-source accommodation in the disposable copy only.
  if [[ -d "$WK/vlc-build/Buildsystem/Tools" && ! -e "$WK/vlc-build/Buildsystem/tools" ]]; then
    ln -s Tools "$WK/vlc-build/Buildsystem/tools"
    echo "added case-compat symlink Buildsystem/tools -> Tools" | tee "$EV/logs/12c3-case-accommodation.log"
    record app_case_accommodation "symlink Buildsystem/tools -> Tools"
  else
    record app_case_accommodation "not-needed"
  fi

  # Does the pinned toolchain provide Apple's genstrings (used by VLC's
  # 'Generate Localized Strings' phase)? Record it either way; if present, put it on PATH
  # for the build (an environment accommodation, no source change).
  GENSTRINGS=$(find "${SWIFT_SDK_BUNDLE:-/nonexistent}" "${XCODE_APP_DIR:-/nonexistent}" \
      /usr/lib/llvm-20 -maxdepth 8 -name genstrings -type f 2>/dev/null | head -1)
  record genstrings_path "${GENSTRINGS:-absent}"
  {
    echo "command -v genstrings: $(command -v genstrings || echo absent)"
    echo "search result: ${GENSTRINGS:-absent}"
  } 2>&1 | tee "$EV/logs/12c4-genstrings.log"
  # 16 GB / 4 vCPU runner: the VLC workspace (86 pod targets + 267 Swift/218 ObjC sources)
  # OOMs the hosted runner at default parallelism. Cap concurrent compile tasks.
  XCB_ENV=(env XCODE_SCHEME=VLC-iOS-no-watch
           SWIFT_DRIVER_JOBS=2
           IDEBuildOperationMaxNumberOfConcurrentCompileTasks=2
           SWIFT_DRIVER_SWIFTSCAN_LIB_NOJOBS=1
           SWIFT_ENABLE_EXPLICIT_MODULES=YES)
  if [[ -n "${GENSTRINGS:-}" ]]; then
    XCB_ENV+=(PATH="$(dirname "$GENSTRINGS"):$PATH")
  fi

  # VLC ships VLC-iOS-no-watch precisely to avoid the watchOS SDK; the pinned slim SDK store
  # contains only iPhoneOS/iPhoneSimulator, and ENABLE_DEBUG_DYLIB=NO avoids the app-extension
  # debug-dylib linker gap (ios-linux/xtool#18).
  XCB_IBTOOL=()
  if [[ -x "$WK/toolwrap/ibtool" ]]; then
    XCB_IBTOOL=(IBTOOL="$WK/toolwrap/ibtool")
    record ibtool_wrapper_used "$WK/toolwrap/ibtool"
  else
    record ibtool_wrapper_used "none"
  fi

  measure 12d-xcodebuild-build "$WK/vlc-build" -- "${XCB_ENV[@]}" "${XCB_IBTOOL[@]}" \
    "$X86SIM_BIN" tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
    -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
    ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
    -derivedDataPath "$WK/vlc-build/DerivedData" -jobs 2 ONLY_ACTIVE_ARCH=YES SWIFT_ENABLE_EXPLICIT_MODULES=YES DEBUG_INFORMATION_FORMAT=dwarf build \
    2>&1 | tee "$EV/logs/12d-xcodebuild-build.console.log"
  XCB_RC=$(rc_of 12d-xcodebuild-build)
  record xcodebuild_build_rc "$XCB_RC"
  record build_variant "default"

  # Xcode 26 Icon Composer bundles (.icon) are not parsed by the pinned actool
  # ("unsupported Icon Composer fill \"automatic\""). The project also ships a classic
  # AppIcon.appiconset, so retry with the .icon resources excluded and AppIcon selected.
  # This is a documented build-setting accommodation; the application is untouched.
  if [[ "$XCB_RC" != "0" ]] && grep -q "unsupported Icon Composer fill" "$EV/logs/12d-xcodebuild-build.log"; then
    echo "retrying with classic AppIcon (excluding .icon bundles)" | tee "$EV/logs/12d2-icon-fallback.log"
    measure 12d2-xcodebuild-icon-fallback "$WK/vlc-build" -- "${XCB_ENV[@]}" "${XCB_IBTOOL[@]}" \
      "$X86SIM_BIN" tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
      -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
      "ASSETCATALOG_COMPILER_APPICON_NAME=" \
      "EXCLUDED_SOURCE_FILE_NAMES=VLC26.icon VLC26-christmas.icon VLC26-dev-blue.icon" \
      ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      -derivedDataPath "$WK/vlc-build/DerivedData" -jobs 2 ONLY_ACTIVE_ARCH=YES SWIFT_ENABLE_EXPLICIT_MODULES=YES DEBUG_INFORMATION_FORMAT=dwarf build \
      2>&1 | tee "$EV/logs/12d2-xcodebuild-icon-fallback.console.log"
    XCB2_RC=$(rc_of 12d2-xcodebuild-icon-fallback)
    record xcodebuild_build_rc "$XCB2_RC"
    record build_variant "icon-fallback-empty"
    XCB_RC="$XCB2_RC"

    # Last resort: drop the icon-name requirement per target by pointing at the app's classic
    # set only, and make the asset catalogs tolerate a missing icon for the extension targets.
    if [[ "$XCB_RC" != "0" ]]; then
      echo "retrying with icons excluded entirely" | tee "$EV/logs/12d3-icon-off.log"
      measure 12d3-xcodebuild-icon-off "$WK/vlc-build" -- "${XCB_ENV[@]}" "${XCB_IBTOOL[@]}" \
        "$X86SIM_BIN" tool xcodebuild -workspace VLC.xcworkspace -scheme VLC-iOS-no-watch \
        -configuration Debug -sdk iphonesimulator -destination "generic/platform=iOS Simulator" \
        "ASSETCATALOG_COMPILER_APPICON_NAME=" "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME=" \
        "EXCLUDED_SOURCE_FILE_NAMES=*.icon" \
        ENABLE_DEBUG_DYLIB=NO CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
        -derivedDataPath "$WK/vlc-build/DerivedData" -jobs 2 ONLY_ACTIVE_ARCH=YES SWIFT_ENABLE_EXPLICIT_MODULES=YES DEBUG_INFORMATION_FORMAT=dwarf build \
        2>&1 | tee "$EV/logs/12d3-xcodebuild-icon-off.console.log"
      XCB3_RC=$(rc_of 12d3-xcodebuild-icon-off)
      record xcodebuild_build_rc "$XCB3_RC"
      record build_variant "icon-off"
      XCB_RC="$XCB3_RC"
    fi
  fi
  # App Intents SDK surface: the interface must declare the protocols/macros the expansions use.
  {
    IF_DIR="$SDKROOT_SIM/System/Library/Frameworks/AppIntents.framework/Modules"
    echo "interface dir: $IF_DIR"; ls "$IF_DIR" 2>&1 | head -5
    IF=$(find "$IF_DIR" -name "*.swiftinterface" 2>/dev/null | head -1)
    echo "interface: ${IF:-absent}"
    if [[ -n "${IF:-}" ]]; then
      echo "_IntentValueRepresentable declarations: $(grep -c 'protocol _IntentValueRepresentable' "$IF")"
      echo "_IntentValue declarations: $(grep -c 'protocol _IntentValue' "$IF")"
      echo "macro AppEntity declarations: $(grep -c 'macro AppEntity' "$IF")"
      echo "EntityProperty declarations: $(grep -c 'class EntityProperty' "$IF")"
      echo "--- macro decl snippets ---"
      grep -m3 -nE "macro (AppEntity|AppIntent|AppEnum)" "$IF" | cut -c1-200
      echo "--- protocol decl snippets ---"
      grep -m3 -nE "protocol (_IntentValue|_IntentValueRepresentable)" "$IF" | cut -c1-200
    fi
  } 2>&1 | tee "$EV/logs/12c6-appintents-interface.log"

  # IB tool + SwiftPM summary (after the build): the pinned SDK ibtool retries SweetPad with a normalized document. Record
  # the retry/error counts so a later reader is not misled by first-attempt stderr.
  {
    echo "ibtool_retries=$(grep -c 'retried sweetpad compile with normalized' "$EV/logs/12d-xcodebuild-build.log" 2>/dev/null || echo 0)"
    echo "compilexib=$(grep -c 'CompileXIB' "$EV/logs/12d-xcodebuild-build.log" 2>/dev/null || echo 0)"
    echo "ibtool_first_attempt_errors=$(grep -c 'com.apple.ibtool.errors' "$EV/logs/12d-xcodebuild-build.log" 2>/dev/null || echo 0)"
    echo "swiftpm_module_errors=$(grep -cE 'unable to resolve module dependency|XKKeychain.h. file not found' "$EV/logs/12d-xcodebuild-build.log" 2>/dev/null || echo 0)"
  } 2>&1 | tee "$EV/logs/12c4-ibtool-summary.log"



  # The no-watch scheme's product is named VLC-iOS-no-watch.app (PRODUCT_NAME differs from the
  # app's display name), so accept any VLC*.app under the simulator products directory.
  APP12=$(find "$WK/vlc-build/DerivedData/Build/Products" -maxdepth 3 -name "VLC for iOS.app" -type d 2>/dev/null | head -1)
  if [[ -z "${APP12:-}" ]]; then
    APP12=$(find "$WK/vlc-build/DerivedData/Build/Products" -maxdepth 3 -name "VLC*.app" -type d 2>/dev/null | head -1)
  fi
  XCB_APP_PATH="$APP12"
  record xcodebuild_app "${APP12:-absent}"
  {
    echo "xcodebuild_build_rc=$XCB_RC"
    echo "app=${APP12:-absent}"
    if [[ -n "${APP12:-}" ]]; then
      du -sh "$APP12"
      echo "--- bundle overview ---"
      ls "$APP12" | head -25
      echo "--- embedded frameworks ---"; ls "$APP12/Frameworks" 2>/dev/null | head -20
      echo "--- nested appex ---"; find "$APP12" -name "*.appex" | head -10
      echo "--- executable linked libraries (first 25) ---"
      exe="$APP12/VLC for iOS"
      "${LLVM_HOME:-/usr/lib/llvm-20}/bin/llvm-objdump" --macho --dylibs-used "$exe" 2>/dev/null | head -25
      echo "--- architecture ---"; file "$exe"
    else
      echo "--- last errors ---"
      grep -iE "error:|fatal error|BUILD FAILED|The following build commands failed" "$EV/logs/12d-xcodebuild-build.log" | tail -25
    fi
  } 2>&1 | tee "$EV/logs/12-xcodebuild-summary.log"

  # Signing/entitlements evidence: VLC reads its App Group at launch, so a bundle without
  # com.apple.security.application-groups cannot start.
  if [[ -n "${XCB_APP_PATH:-}" && -d "${XCB_APP_PATH:-/nonexistent}" ]]; then
    {
      echo "app=$XCB_APP_PATH"
      echo "codesign: $(command -v codesign || echo absent)"
      echo "rcodesign: $(command -v rcodesign || echo absent)"
      echo "x86sim tool list:"; "$X86SIM_BIN" tool --help 2>&1 | head -10 || true
      for tool in codesign rcodesign; do
        if command -v "$tool" >/dev/null 2>&1; then
          echo "--- $tool -d --entitlements ---"
          "$tool" -d --entitlements :- "$XCB_APP_PATH" 2>&1 | head -30 || true
        fi
      done
      echo "--- embedded.mobileprovision? ---"; ls -l "$XCB_APP_PATH/embedded.mobileprovision" 2>&1 | head -2
    } 2>&1 | tee "$EV/logs/12y-entitlements.log"
  fi


  # Preserve the built bundle, then free the build tree before the simulator boots: three
  # hosted-runner jobs died at ~64 min when the 27 GB runtime was fetched and booted while
  # DerivedData (several GB) stayed resident.
  if [[ -n "${XCB_APP_PATH:-}" && -d "${XCB_APP_PATH:-/nonexistent}" ]]; then
    mkdir -p "$WK/app-copy"
    cp -a "$XCB_APP_PATH" "$WK/app-copy/VLC.app" 2>/dev/null || true
    if [[ -d "$WK/app-copy/VLC.app" ]]; then
      XCB_APP_PATH="$WK/app-copy/VLC.app"
      record xcodebuild_app_copy "$XCB_APP_PATH"
      du -sh "$XCB_APP_PATH" 2>&1 | tee -a "$EV/logs/12z-app-copy.log"
    fi
    # VLC reads its App Group at launch (InboxManager / MediaModel), and the xcodebuild build
    # cannot sign on this toolchain (it tries to codesign pod .a archives), so sign the copied
    # bundle ad-hoc with explicit entitlements before installing it.
    cat > "$WK/ents.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.application-groups</key>
    <array><string>group.com.example.vlc-ios</string></array>
    <key>get-task-allow</key><true/>
    <key>application-identifier</key><string>com.example.vlc-ios</string>
</dict>
</plist>
PLIST
    if command -v rcodesign >/dev/null 2>&1; then
      measure 12s-sign-app "$WK" -- rcodesign sign --entitlements-xml-file "$WK/ents.plist" \
        "$XCB_APP_PATH" 2>&1 | tee "$EV/logs/12s-sign-app.console.log"
      record adhoc_sign_rc "$(rc_of 12s-sign-app)"
      timeout 60 rcodesign print-signature-info "$XCB_APP_PATH" 2>&1 | head -20 \
        | tee "$EV/logs/12s-sign-info.log" || true
    else
      record adhoc_sign_rc "rcodesign-absent"
    fi
    rm -rf "$WK/vlc-build/DerivedData" 2>/dev/null || true
    sync || true
    df -h / 2>&1 | tee -a "$EV/logs/12z-app-copy.log"
  fi
else
  echo "x86sim unavailable; workspace build not attempted" | tee "$EV/logs/12-x86sim-missing.log"
fi

# =============================================================================
say "13. Phase C/D/E on the real .app: device, install, launch, playback, lifecycle"
# =============================================================================
REAL_APP="$XCB_APP_PATH"
DEV=vlc09
BUNDLE=com.example.vlc-ios
RUNTIME_KIND=app
# If the application could not be built, still exercise the device pipeline and the VLCKit
# runtime with the SwiftPM probe app that links and embeds the same VLCKit.xcframework.
if [[ ( -z "${REAL_APP:-}" || ! -d "$REAL_APP" ) && -n "${SPM_APP:-}" && -d "${SPM_APP:-}" ]]; then
  REAL_APP="$SPM_APP"
  BUNDLE=com.example.vlckitspmprobe
  RUNTIME_KIND=probe
  record runtime_fallback_app "$REAL_APP"
  record runtime_fallback_bundle "$BUNDLE"
fi
if [[ -z "${REAL_APP:-}" || ! -d "$REAL_APP" ]]; then
  echo "no application bundle built; runtime phases skipped" | tee "$EV/logs/13-runtime-skipped.log"
elif [[ "$PHASE" == "build" ]]; then
  echo "phase=build: runtime phases skipped (app=$REAL_APP)" | tee "$EV/logs/13-runtime-skipped.log"
elif [[ ! -x "${X86SIM_BIN:-}" ]]; then
  echo "x86sim unavailable" | tee "$EV/logs/13-runtime-skipped.log"
else
  X=("$X86SIM_BIN")
  mkdir -p "$EV/devices"
  dismiss_system_ui() { # dismiss first-run onboarding or permission alerts if present
    local step=$1
    local labels=("Allow" "OK" "Continue" "Get Started" "Done" "Close" "Not Now" "Skip")
    for label in "${labels[@]}"; do
      if timeout 45 "${X[@]}" --phone "$DEV" tap "$label" >/dev/null 2>&1; then
        echo "dismissed: $label" | tee -a "$EV/logs/$step.log"
        sleep 2
      fi
    done
  }


  # Media fixtures for the local-file test (generated here; the runner image has no ffmpeg).
  if ! command -v ffmpeg >/dev/null 2>&1; then
    sudo apt-get update -qq >/dev/null 2>&1 || true
    sudo apt-get install -y --no-install-recommends ffmpeg >/dev/null 2>&1 || true
  fi
  if command -v ffmpeg >/dev/null 2>&1; then
    measure 13-prep-fixtures "$WK" -- bash "$APP/scripts/make-media-fixtures.sh" "$EV/fixtures" \
      2>&1 | tee "$EV/logs/13-prep-fixtures.console.log"
    record fixtures_rc "$(rc_of 13-prep-fixtures)"
  else
    echo "ffmpeg unavailable; fixtures skipped" | tee "$EV/logs/13-prep-fixtures.log"
    record fixtures_rc "no-ffmpeg"
  fi
  {
    echo "== create device =="
    "${X[@]}" device create --model "iPhone 17 Pro" "$DEV" 2>&1 | tail -4 || true
    echo "== start =="
    # New CLI: `x86sim start NAME`; older builds accept `boot NAME`.
    "${X[@]}" start "$DEV" 2>&1 | tail -6 || true
    sleep 5
    "${X[@]}" device list 2>&1 | tail -4 || true
    echo "== wait for springboard (snapshot poll, max 300s) =="
    for attempt in $(seq 1 30); do
      if timeout 30 "${X[@]}" --phone "$DEV" snapshot 2>/dev/null | grep -q "front com.apple.springboard"; then
        echo "springboard ready after ${attempt}0s"; break
      fi
      sleep 10
    done
    "${X[@]}" --phone "$DEV" snapshot 2>&1 | head -6 || true
    echo "== device list =="
    "${X[@]}" device list 2>&1 | tail -6 || true
  } 2>&1 | tee "$EV/logs/13a-device.log"

  measure 13b-install "$WK" -- timeout 300 "${X[@]}" --phone "$DEV" install "$REAL_APP" \
    2>&1 | tee "$EV/logs/13b-install.console.log"
  record install_rc "$(rc_of 13b-install)"

  # Local media fixtures into the app's Documents (VLC indexes this folder).
  CONT=$("${X[@]}" --phone "$DEV" get_app_container "$BUNDLE" data 2>/dev/null | tail -1)
  record app_container "${CONT:-unknown}"
  if [[ -n "${CONT:-}" && -d "$CONT" && -d "$EV/fixtures" ]]; then
    mkdir -p "$CONT/Documents"
    cp -f "$EV"/fixtures/*.mp4 "$EV"/fixtures/*.mkv "$EV"/fixtures/*.webm \
          "$EV"/fixtures/*.flac "$EV"/fixtures/*.mp3 "$EV"/fixtures/*.srt \
          "$CONT/Documents/" 2>/dev/null || true
    ls -l "$CONT/Documents" | tee "$EV/logs/13c-fixtures.log"
    record fixtures_copied "$(ls "$CONT/Documents" 2>/dev/null | wc -l)"
  fi

  # `--console` keeps stdout/stderr (NSLog, abort reason) for the lifetime of the app.
  measure 13d-launch "$WK" -- timeout "${LAUNCH_SECS:-90}" "${X[@]}" --phone "$DEV" launch --oslog "$BUNDLE" \
    2>&1 | tee "$EV/logs/13d-launch.console.log"
  record launch_rc "$(rc_of 13d-launch)"
  sleep 10
  dismiss_system_ui 13d-dismiss
  for i in 1 2 3; do
    "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | head -4 | tee -a "$EV/logs/13e-state-ticks.log"
    sleep 6
  done

  {
    echo "== app-state =="; "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | head -20
    echo "== crash/log excerpt =="; timeout 60 "${X[@]}" --phone "$DEV" logs "$BUNDLE" 2>&1 | tail -40
  } 2>&1 | tee "$EV/logs/13e-state.log"

  {
    echo "== snapshot (launch) =="
    timeout 90 "${X[@]}" --phone "$DEV" snapshot 2>&1 | head -80
  } 2>&1 | tee "$EV/logs/13f-snapshot-launch.log"
  timeout 60 "${X[@]}" --phone "$DEV" screenshot "$EV/devices/01-launch.png" 2>&1 | tail -2 || true
  timeout 60 "${X[@]}" --phone "$DEV" screenshot "$EV/devices/02-launch-2x.png" 3 2>&1 | tail -1 || true
  record launch_screenshot "$(ls "$EV/devices" 2>/dev/null | tr '\n' ' ')"

  # --- Phase D: navigate the real UI ------------------------------------------------
  ensure_media_visible() { # make sure a media cell is on screen (folders may need entering)
    local attempt
    for attempt in 1 2 3 4; do
      if timeout 60 "${X[@]}" --phone "$DEV" snapshot 2>/dev/null | grep -q "id:mediaCell"; then
        echo "media cell visible (attempt $attempt)" | tee -a "$EV/logs/13h-media-retry.log"
        return 0
      fi
      # VLC groups local files in folders ("Documents", "Local Files"); try to enter them.
      timeout 30 "${X[@]}" --phone "$DEV" tap "Documents" >/dev/null 2>&1 || true
      sleep 3
      timeout 30 "${X[@]}" --phone "$DEV" tap "Local Files" >/dev/null 2>&1 || true
      sleep 5
    done
    return 1
  }

  tap_ui() { # tap_ui <label-or-id> <step-name>
    local target=$1 name=$2
    {
      echo "== tap $target =="
      timeout 90 "${X[@]}" --phone "$DEV" tap "$target" 2>&1 | tail -6
      sleep 4
      timeout 90 "${X[@]}" --phone "$DEV" snapshot 2>&1 | head -60
    } > "$EV/logs/$name.log" 2>&1 || true
    timeout 60 "${X[@]}" --phone "$DEV" screenshot "$EV/devices/$name.png" 2>&1 | tail -1 || true
  }

  if [[ "$RUNTIME_KIND" == "app" ]]; then
  tap_ui "Video" 13g-tab-video
  ensure_media_visible || true
  tap_ui "id:mediaCell" 13h-open-media
  sleep 8
  dismiss_system_ui 13i-dismiss
  timeout 60 "${X[@]}" --phone "$DEV" screenshot "$EV/devices/13i-playing.png" 2>&1 | tail -1 || true
  # F-02/F-06 signal: are player controls (playPause / scrub bar) on screen?
  timeout 90 "${X[@]}" --phone "$DEV" snapshot 2>&1 | head -60 | tee "$EV/logs/13i-playing-snapshot.log" || true
  if grep -qE "playPause|videoPlayerScrubBar|Play|Pause" "$EV/logs/13i-playing-snapshot.log"; then
    record playback_controls_visible true
  else
    record playback_controls_visible false
  fi
  # Performance/stability sampling while playing (RSS/CPU from app-state).
  for i in $(seq 1 5); do
    "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | head -3 | tee -a "$EV/logs/13i-perf.log"
    sleep 2
  done
  {
    echo "== app-state while playing =="; "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | head -15
    echo "== playback-related log lines =="
    timeout 60 "${X[@]}" --phone "$DEV" logs "$BUNDLE" 2>&1 \
      | grep -iE "vlc|vout|audio|decoder|video|error|fail" | tail -40
  } 2>&1 | tee "$EV/logs/13j-playback.log"

  # 10 s recording of the running app: evidence that a video output other than black exists.
  if "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | grep -q "running"; then
    timeout 90 "${X[@]}" --phone "$DEV" io recordVideo --secs 10 "$EV/devices/13k-playback.mp4" \
      2>&1 | tail -3 || true
  else
    echo "app not running at recording time; 10 s clip skipped" | tee "$EV/logs/13k-record-skipped.log"
  fi

  # --- Phase C lifecycle: home, relaunch, state -------------------------------------
  {
    echo "== home =="; timeout 60 "${X[@]}" --phone "$DEV" key home 2>&1 | tail -3 || true
    sleep 5
    echo "== relaunch =="; timeout 90 "${X[@]}" --phone "$DEV" launch "$BUNDLE" 2>&1 | tail -3 || true
    sleep 10
    echo "== app-state after relaunch =="; "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | head -15
  } 2>&1 | tee "$EV/logs/13l-lifecycle.log"
  timeout 60 "${X[@]}" --phone "$DEV" screenshot "$EV/devices/13m-relaunch.png" 2>&1 | tail -1 || true

  # UI settings tab + audio tab smoke checks (F-01 surface coverage)
  tap_ui "Settings" 13n-tab-settings
  tap_ui "Audio" 13o-tab-audio
  else
    echo "runtime kind=probe: VLC app UI steps skipped (no VLC.app)" | tee "$EV/logs/13g-probe-note.log"
    tap_ui "xtool swift-only probe" 13g-probe-screen || true
  fi

  # 2x fidelity pass (QUAL_MODE=2x/both): higher-resolution rendering + one screenshot.
  if [[ "${MODE}" == "2x" || "${MODE}" == "both" ]]; then
    timeout 60 "${X[@]}" --phone "$DEV" fidelity high 2>&1 | tail -2 | tee "$EV/logs/13q-fidelity.log" || true
    sleep 5
    timeout 90 "${X[@]}" --phone "$DEV" screenshot "$EV/devices/13q-2x.png" 2>&1 | tail -1 \
      | tee -a "$EV/logs/13q-fidelity.log" || true
    "${X[@]}" --phone "$DEV" app-state "$BUNDLE" 2>&1 | head -3 | tee -a "$EV/logs/13q-fidelity.log" || true
  fi

  # Full os_log + crash record for the app under test (explains an abort), then stop the
  # device so the runner can wipe its private prefix cleanly.
  timeout 90 "${X[@]}" --phone "$DEV" logs "$BUNDLE" 2>&1 | tail -80 | tee "$EV/logs/13p-oslog.log" || true
  timeout 60 "${X[@]}" --phone "$DEV" shutdown 2>&1 | tail -2 \
    || timeout 60 "${X[@]}" stop "$DEV" 2>&1 | tail -2 || true
  sleep 3
  # Delete the device (its JIT cache under the runner's private dir can hold files the
  # runner user cannot remove later, which fails the workflow's cleanup step).
  timeout 120 "${X[@]}" device delete "$DEV" --stop 2>&1 | tail -3 || true
fi

# =============================================================================
say "11. verdict"
# =============================================================================
python3 - "$EV" <<'PY' 2>&1 | tee "$EV/logs/11-verdict.log"
import json, os, sys
ev = sys.argv[1]
facts = json.load(open(os.path.join(ev, "meta/facts.json")))
meta = {}
for name in os.listdir(os.path.join(ev, "meta")):
    if name.endswith(".json") and name not in ("facts.json", "probe-receipt.json", "probe-spm-receipt.json"):
        meta[name[:-5]] = json.load(open(os.path.join(ev, "meta", name)))

verdict = dict(facts)
verdict["app_buildable"] = bool(facts.get("probe_app") not in (None, "absent") and facts.get("app_xtool_build_rc") == 0)
verdict["metrics"] = meta
json.dump(verdict, open(os.path.join(ev, "phase-b-empirical.json"), "w"), indent=2)

app = lambda k: facts.get(k)
lines = ["# Phase B empirical results (VLC for iOS)", ""]
lines += [
    f"* application revision: `{app('app_head')}`",
    f"* xcodebuild available: **{app('xcodebuild_available')}**",
    f"* `xtool dev build` on the application: rc={app('app_xtool_build_rc')}",
    f"* `pod install` (1.16.2): rc={app('cocoapods_rc')}",
    f"* SwiftPM resolve of VLCKit 4.0.0-a27: rc={app('swiftpm_resolve_rc')}",
    f"* probe A (prebuilt VLCKit xcframework + ObjC/Swift + actool): rc={app('probe_build_rc')} app={app('probe_app')}",
    f"* probe B (prefix header / script phase / extension): rc={app('probe_b_rc')} app={app('probe_b_app')}",
    f"* probe C (SwiftPM binaryTarget): noresolve rc={app('probe_spm_noresolve_rc')} resolve rc={app('probe_spm_resolve_rc')} build rc={app('probe_spm_build_rc')} app={app('probe_spm_app')}",
    f"* probe D (.xib): rc={app('probe_xib_rc')}",
    f"* probe A + forced Darwin clang resource dir (root-cause experiment): rc={app('probe_rd_rc')} app={app('probe_rd_app')}",
    f"* probe E (Swift-only v2 app control): rc={app('probe_swift_rc')} app={app('probe_swift_app')}",
    f"* #38 verification (macro Info.plist): build rc={app('macro_probe_build_rc')} app={app('macro_probe_app')}",
    f"* probe A + resource dir + module feature: rc={app('probe_rd_feature_rc')} app={app('probe_rd_feature_app')}",
    f"* x86sim Swift Build: setup rc={app('x86sim_swiftbuild_setup_rc')} pod rc={app('x86sim_pod_install_rc')} "
    f"xcodebuild -list rc={app('xcodebuild_list_rc')} build rc={app('xcodebuild_build_rc')} app={app('xcodebuild_app')}",
    f"* runtime: install rc={app('install_rc')} launch rc={app('launch_rc')} "
    f"playback_controls_visible={app('playback_controls_visible')}",
    "", "## measured steps", "",
    "| step | rc | wall_s | cpu_s | peak_rss_mb |", "|---|---|---|---|---|",
]
for name, m in sorted(meta.items()):
    lines.append(f"| {name} | {m.get('returncode')} | {m.get('wall_seconds')} | "
                 f"{m.get('cpu_seconds')} | {m.get('peak_rss_mb')} |")
open(os.path.join(ev, "phase-b-summary.md"), "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
PY

say "done: evidence in $EV"
find "$EV" -maxdepth 2 -type f | sed 's|^|  |' | head -40
exit 0
