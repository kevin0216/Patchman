#!/bin/sh
# pmsplash host test (boot splash from the LOGO partition)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../../targets/nw-zx300/native/pmsplash.cpp"
PART5="${1:-/Volumes/Data/patchman-zx300-work/w1-rekey/parts/5.bin}"
if [ ! -f "$PART5" ]; then
    echo "SKIP: no Walkman One LOGO partition at $PART5"
    exit 0
fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pmsplash-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
FAIL=0
ok() { echo "ok    $*"; }
bad() { echo "FAIL  $*"; FAIL=1; }

${CXX:-c++} -std=c++11 -O2 -Wall -Wextra -Wno-unused-parameter -Werror -DPM_HOST "$SRC" -o "$WORK/pmsplash"
python3 -I "$HERE/reference.py" unframe "$PART5" "$WORK/p12.bin"

# Walkman One's partition: exit code, sha256, header, 39 images
if OUT_SHA="$("$WORK/pmsplash" "$WORK/p12.bin" "$WORK/out.bin")"; then ok "exit 0 on Walkman One's partition"; else bad "exit $? on Walkman One's partition"; fi
[ "$OUT_SHA" = "$(shasum -a 256 "$WORK/out.bin" | cut -d' ' -f1)" ] && ok "printed sha256 is the output's" || bad "printed sha256 ($OUT_SHA) is not the output's"
[ ! -e "$WORK/out.bin.tmp" ] && ok "no temporary file left" || bad "temporary file left"
python3 -I "$HERE/reference.py" compare "$PART5" "$WORK/out.bin" || FAIL=1

# Not Walkman One's partition: exit 2, nothing written
for case in out.bin short.bin; do
    [ "$case" = short.bin ] && head -c 1048576 "$WORK/p12.bin" > "$WORK/short.bin"
    set +e
    "$WORK/pmsplash" "$WORK/$case" "$WORK/no.bin" > "$WORK/no.txt" 2>/dev/null
    code=$?
    set -e
    if [ "$code" = 2 ] && [ ! -e "$WORK/no.bin" ] && [ ! -e "$WORK/no.bin.tmp" ] && [ ! -s "$WORK/no.txt" ]; then
        ok "exit 2 and nothing written for $case (not Walkman One's)"
    else
        bad "$case: exit $code, output $(ls "$WORK"/no.bin* 2>/dev/null | wc -l | tr -d ' ') file(s)"
    fi
done

[ "$FAIL" = 0 ] && echo "PASS" || { echo "FAILED"; exit 1; }
