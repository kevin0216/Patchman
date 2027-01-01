#!/bin/sh
# Nextman Lite release build for NW-ZX300 (WORK OUT_DIR)
set -eu
[ $# -eq 2 ] || { echo "usage: sh $0 WORK OUT_DIR" >&2; exit 2; }
WORK=$1 OUT=$2
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
T="$REPO/source/targets/nw-zx300"
die() { echo "make-zx300: $*" >&2; exit 1; }
for f in sysroot-zx300 upstream/Patchman_NW-A55.zip; do
    [ -e "$WORK/$f" ] || die "missing $WORK/$f"
done
PLAYER=
[ -e "$WORK/zx300/HgrmMediaPlayerApp_n" ] && PLAYER="$WORK/zx300/HgrmMediaPlayerApp_n"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/make-zx300.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

# 1. Native helpers rebuild to what bin/ holds
sh "$T/native/build.sh" "$WORK/sysroot-zx300" "$TMP/native" > "$TMP/native.log" 2>&1 || { cat "$TMP/native.log"; die "native/build.sh failed"; }
for f in "$TMP/native"/*; do
    b="$(basename "$f")"
    cmp -s "$f" "$T/bin/$b" || die "a rebuilt $b differs from bin/$b"
done

# 2. Version: build date and time
V="$(date +%Y.%m.%d.%H%M)"
sed -i.bak "s/^var version = \".*\"/var version = \"$V\"/" "$T/ui/info/InfoVersion.js" && rm -f "$T/ui/info/InfoVersion.js.bak"
echo "version $V"

# 3. Pins, 4. Package, 5. Preflight
python3 -I -B "$REPO/source/tools/pin-zx300.py" "$WORK/upstream/Patchman_NW-A55.zip" --no-build > "$TMP/pin.log" 2>&1 ||
    { cat "$TMP/pin.log"; die "pin-zx300.py failed"; }
mkdir -p "$OUT"
python3 -I -B "$REPO/source/tools/build-zx300.py" "$WORK/upstream/Patchman_NW-A55.zip" "$OUT" ${PLAYER:+--zx300-player "$PLAYER"} > "$TMP/build.log" 2>&1 ||
    { cat "$TMP/build.log"; die "build-zx300.py failed"; }
grep -E '^PASS wrote' "$TMP/build.log" | tail -1
rc=0
sh "$REPO/source/tests/test-zx300-preflight.sh" $PLAYER > "$OUT/preflight.log" 2>&1 || rc=$?
[ $rc -eq 0 ] || { grep -E 'not ok|FAIL' "$OUT/preflight.log" | head -20; die "preflight failed (log: $OUT/preflight.log)"; }
echo "preflight: $(grep -c '^ok ' "$OUT/preflight.log") ok"
echo "== Nextman Lite $V: $OUT"
