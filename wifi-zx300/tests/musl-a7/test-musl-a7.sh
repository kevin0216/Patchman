#!/usr/bin/env bash
# test-musl-a7.sh: optional host test of the Cortex-A7 musl libc
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VOLUME="${MUSL_A7_VOLUME:-patchman-zx300-wifi-work}"
TC_VOLUME="${MUSL_A7_TC_VOLUME:-$VOLUME}"
OUT="${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/musl-a7-test.XXXXXX")}"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
cp "$HERE"/build-tests.sh "$HERE"/run-tests.sh "$HERE"/hello.c "$HERE"/libctest.c "$HERE"/mapsum.py "$OUT/"
if [ -n "${MUSL_A7_SYSROOT:-}" ]; then SYS=(-v "$MUSL_A7_SYSROOT:/sysroot:ro")
else SYS=(-v "$VOLUME:/a7vol:ro" -e A7VOL=1); fi
# Volume keeps the sysroot at userland/musl-a7-sysroot, build-tests.sh expects /sysroot
docker run --rm --network none --platform linux/amd64 -v "$TC_VOLUME:/tc:ro" "${SYS[@]}" -v "$OUT:/t" \
    patchman-zx300-wifi-build:1 bash -c '[ -z "${A7VOL:-}" ] || ln -s /a7vol/userland/musl-a7-sysroot /sysroot; bash /t/build-tests.sh' \
    >"$OUT/build.log" 2>&1 || { tail -30 "$OUT/build.log"; exit 1; }
docker run --rm --network none -v "$OUT:/t" alpine:latest sh /t/run-tests.sh | tee "$OUT/run.log"
if grep -q DIFFERENT "$OUT/run.log"; then echo "FAIL: outputs differ (see $OUT)"; exit 1; fi
echo "PASS: every hello/libctest variant gives the stock (ARMv5TE) output; evidence in $OUT"
