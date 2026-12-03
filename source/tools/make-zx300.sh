#!/bin/sh
# Build a Nextman release for NW-ZX300 in one go: the card emulator's helpers, the version stamp,
# the pins, the package and the preflight test.
#
#   sh source/tools/make-zx300.sh normal   WORK OUT_DIR
#   sh source/tools/make-zx300.sh personal WORK OUT_DIR
#
# WORK holds what the build needs and this tree never keeps (docs/ZX300-PORT.md says where each
# comes from):
#   WORK/sysroot-zx300/               the device libraries native/build.sh links against
#   WORK/upstream/Patchman_NW-A55.zip the official Patchman v1.5.1 release
#   WORK/zx500/dsee/                  tools/zx500-dsee.py's folder (DSEE Ultimate's engine and model)
#   WORK/cassette/                    tools/cassette-art.py's folder (r45: Wampy's tapes and reels)
#   WORK/zx300/HgrmMediaPlayerApp_n   Walkman One's player (optional: the player rebuild proof)
#
# normal: the public build, from this tree as it is. It rebuilds the card emulator's helpers
# (bin/pmnfc, bin/libpm_nfcemu.so: generic FeliCa only), stamps ui/info/InfoVersion.js with the
# date and time, regenerates the pins (pin-zx300.py), builds the package into OUT_DIR
# (build-zx300.py) and runs the preflight test: it changes the tree as a release does.
#
# personal: a local build that is never published. Its own parts are in personal/ at the top of
# the repository, which git ignores (they are not part of this tree):
#   personal/overlay/   files laid over the tree, by their path in it (new ones, or in place of ours)
#   personal/cxxflags   its compiler options for the helpers (e.g. -DPMNFC_PERSONAL)
#   personal/apply.py   run with the staged tree's path: its other changes (package members, ...)
# The tree is copied to a staging folder first and the build runs there, so a personal build
# changes nothing here; its package goes to OUT_DIR, which must not be a public build's.
#
# The other helpers in bin/ do not depend on the variant and are not replaced: the script says when
# a rebuilt one differs (rebuild them on purpose, as their own change).
set -eu
usage() { echo "usage: sh $0 normal|personal WORK OUT_DIR" >&2; exit 2; }
[ $# -eq 3 ] || usage
MODE=$1 WORK=$2 OUT=$3
case "$MODE" in normal|personal) ;; *) usage ;; esac
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
die() { echo "make-zx300: $*" >&2; exit 1; }
for f in sysroot-zx300 upstream/Patchman_NW-A55.zip zx500/dsee cassette; do
    [ -e "$WORK/$f" ] || die "missing $WORK/$f"
done
PLAYER=
[ -e "$WORK/zx300/HgrmMediaPlayerApp_n" ] && PLAYER="$WORK/zx300/HgrmMediaPlayerApp_n"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/make-zx300.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

if [ "$MODE" = personal ]; then
    P="$REPO/personal"
    [ -d "$P/overlay" ] || die "no personal build here ($P/overlay)"
    ROOT="$TMP/stage"
    mkdir "$ROOT"
    # the tree as it is (tracked or not), without git, build output or the personal folder itself
    (cd "$REPO" && tar -cf - --exclude ./.git --exclude ./personal --exclude ./netplay-zx300/target \
        --exclude '__pycache__' --exclude '.DS_Store' --exclude './dist' .) | (cd "$ROOT" && tar -xf -)
    (cd "$P/overlay" && tar -cf - --exclude '.DS_Store' .) | (cd "$ROOT" && tar -xf -)
    [ ! -f "$P/apply.py" ] || python3 -I -B "$P/apply.py" "$ROOT"
    CXXFLAGS="$(cat "$P/cxxflags" 2>/dev/null || true)"
else
    ROOT="$REPO"
    CXXFLAGS=
fi
T="$ROOT/source/targets/nw-zx300"
echo "== $MODE build in $ROOT"

# 1. the card emulator's helpers (the variant's)
PM_CXXFLAGS="$CXXFLAGS" sh "$T/native/build.sh" "$WORK/sysroot-zx300" "$TMP/native" | grep -E 'pmnfc|nfcemu' || true
cp "$TMP/native/pmnfc" "$TMP/native/libpm_nfcemu.so" "$T/bin/"
for f in "$TMP/native"/*; do
    b="$(basename "$f")"
    case "$b" in pmnfc|libpm_nfcemu.so) ;; *) cmp -s "$f" "$T/bin/$b" || echo "note: a rebuilt $b differs from bin/$b (kept bin/'s)" ;; esac
done

# 2. the version people see: the build's date and time; a personal build's is tagged with the
# repository's commit, YYYY.MM.DD.HHMM.pb-XXXXXXXX
V="$(date +%Y.%m.%d.%H%M)"
if [ "$MODE" = personal ]; then V="$V.pb-$(git -C "$REPO" rev-parse --short=8 HEAD)"; fi
sed -i.bak "s/^var version = \".*\"/var version = \"$V\"/" "$T/ui/info/InfoVersion.js" && rm -f "$T/ui/info/InfoVersion.js.bak"
echo "version $V"

# 3. the pins, 4. the package, 5. the preflight (all from the tree being built)
python3 -I -B "$ROOT/source/tools/pin-zx300.py" "$WORK/upstream/Patchman_NW-A55.zip" --zx500-dsee "$WORK/zx500/dsee" --cassette-art "$WORK/cassette" --no-build \
    > "$TMP/pin.log" 2>&1 || { cat "$TMP/pin.log"; die "pin-zx300.py failed"; }
mkdir -p "$OUT"
python3 -I -B "$ROOT/source/tools/build-zx300.py" "$WORK/upstream/Patchman_NW-A55.zip" "$OUT" \
    ${PLAYER:+--zx300-player "$PLAYER"} --zx500-dsee "$WORK/zx500/dsee" --cassette-art "$WORK/cassette" > "$TMP/build.log" 2>&1 ||
    { cat "$TMP/build.log"; die "build-zx300.py failed"; }
grep -E '^PASS wrote' "$TMP/build.log" | tail -1
rc=0
ZX500_DSEE="$WORK/zx500/dsee" CASSETTE_ART="$WORK/cassette" sh "$ROOT/source/tests/test-zx300-preflight.sh" $PLAYER > "$OUT/preflight.log" 2>&1 || rc=$?
[ $rc -eq 0 ] || { grep -E 'not ok|FAIL' "$OUT/preflight.log" | head -20; die "preflight failed (log: $OUT/preflight.log)"; }
echo "preflight: $(grep -c '^ok ' "$OUT/preflight.log") ok"
echo "== $MODE build $V: $OUT"
