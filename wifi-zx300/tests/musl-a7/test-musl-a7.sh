#!/usr/bin/env bash
# test-musl-a7.sh — optional host runner for the Cortex-A7 musl libc test (../../build-musl-a7.sh's own
# checks are the build gate; this links and runs a broad libc test old vs new).
#
#   [MUSL_A7_SYSROOT=DIR | MUSL_A7_VOLUME=VOL] [MUSL_A7_TC_VOLUME=VOL] [OUT=DIR] ./test-musl-a7.sh
#
# build-tests.sh (in patchman-zx300-wifi-build:1, musl.cc GCC 11.2.1) links hello.c and libctest.c
# (printf/strtod round trips, qsort, mem*/str*, libm, fenv, 64-bit division, setjmp, threads, malloc,
# time, regex, wide chars) four ways: old = stock flags (ARMv5TE) + musl.cc's libc; mix = Cortex-A7
# flags (-O2 -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb) + musl.cc's libc; new =
# Cortex-A7 flags + the musl-a7 libc (-B); sronly = --sysroot alone (shows it still takes musl.cc's
# libc). run-tests.sh runs each, stripped and unstripped, under qemu-arm (Docker's binfmt, in the
# alpine image) and compares every output with the old one. Pass: "same" on every line, i.e. two
# distinct output hashes (one for hello, one for libctest). mapsum.py sums .text per input in a map.
# The test folder is copied to OUT (default: a new temporary folder); nothing is written here.
# Containers run with --network none; volumes and the sysroot are mounted read-only.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VOLUME="${MUSL_A7_VOLUME:-patchman-zx300-wifi-work}"
TC_VOLUME="${MUSL_A7_TC_VOLUME:-$VOLUME}"
OUT="${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/musl-a7-test.XXXXXX")}"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
cp "$HERE"/build-tests.sh "$HERE"/run-tests.sh "$HERE"/hello.c "$HERE"/libctest.c "$HERE"/mapsum.py "$OUT/"
if [ -n "${MUSL_A7_SYSROOT:-}" ]; then SYS=(-v "$MUSL_A7_SYSROOT:/sysroot:ro")
else SYS=(-v "$VOLUME:/a7vol:ro" -e A7VOL=1); fi
# The volume keeps the sysroot at userland/musl-a7-sysroot; build-tests.sh expects it at /sysroot.
docker run --rm --network none --platform linux/amd64 -v "$TC_VOLUME:/tc:ro" "${SYS[@]}" -v "$OUT:/t" \
    patchman-zx300-wifi-build:1 bash -c '[ -z "${A7VOL:-}" ] || ln -s /a7vol/userland/musl-a7-sysroot /sysroot; bash /t/build-tests.sh' \
    >"$OUT/build.log" 2>&1 || { tail -30 "$OUT/build.log"; exit 1; }
docker run --rm --network none -v "$OUT:/t" alpine:latest sh /t/run-tests.sh | tee "$OUT/run.log"
if grep -q DIFFERENT "$OUT/run.log"; then echo "FAIL: outputs differ (see $OUT)"; exit 1; fi
echo "PASS: every hello/libctest variant gives the stock (ARMv5TE) output; evidence in $OUT"
