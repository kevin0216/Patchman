#!/bin/sh
# Host test for pmsplash (targets/nw-zx300/native/pmsplash.cpp), the Nextman boot splash made on the
# player from its own LOGO partition.
#
#   sh source/tests/zx300-splash/run-tests.sh [W1_PART5]
#
# W1_PART5: the owner's Walkman One for ZX300 UPG part 5 (MediaTek's LOGO partition, fwpup -z framing)
# or the raw partition; by default the work folder's copy. It is never read from, or written to, the
# repository. Without it the test is skipped (exit 0).
#
# Builds pmsplash for this computer (-DPM_HOST, the system's zlib), runs it on the partition and checks:
# its exit code and printed sha256; the header, 39 images, zeros after the data; images 1-38 byte for
# byte; image 0's pixels equal reference.py's (an independent Python version of the same drawing).
# Then that a partition that is not Walkman One's (pmsplash's own output, a short file) gives exit 2
# and no output. The player build (native/build.sh) is the same source; run under QEMU as a Cortex-A7
# with the player's libz and libm it gave the same partition (see docs/ZX300-PORT.md).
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

if OUT_SHA="$("$WORK/pmsplash" "$WORK/p12.bin" "$WORK/out.bin")"; then ok "exit 0 on Walkman One's partition"; else bad "exit $? on Walkman One's partition"; fi
[ "$OUT_SHA" = "$(shasum -a 256 "$WORK/out.bin" | cut -d' ' -f1)" ] && ok "printed sha256 is the output's" || bad "printed sha256 ($OUT_SHA) is not the output's"
[ ! -e "$WORK/out.bin.tmp" ] && ok "no temporary file left" || bad "temporary file left"
python3 -I "$HERE/reference.py" compare "$PART5" "$WORK/out.bin" || FAIL=1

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
