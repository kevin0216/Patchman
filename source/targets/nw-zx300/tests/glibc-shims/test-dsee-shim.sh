#!/usr/bin/env bash
# test-dsee-shim.sh — r41: libpm_dsee.so (native/dsee.cpp, the DSEE Ultimate shim preloaded into Sony's
# sound service) under qemu with the device's own glibc, no device needed: dsee-harness.c drives the
# nine DSX calls and the app's filter parameter the way the sound service does, with ssfw-stub.c as
# Sony's engine and the NW-ZX500 engine for DSEE Ultimate, and checks the status bar's state file
# (frames through DSEE HX -> "hx", through DSEE Ultimate -> "ultimate", none for a second of ticks -> empty;
# empty at once on a refused track, a failed configuration, EffectFinalizeDSX; the call log) and
# that the Bluetooth switch still reaches Sony's service. Ends with DSEE SHIM: PASS or FAIL.
#
#   [SHIM=<libpm_dsee.so>] [ZX500_DSEE=<tools/zx500-dsee.py output>] [SYSROOT=<device libs>] \
#   [RLIB=<device /lib>] [SHIM_DL=<build-glibc-shims.sh downloads>] [PM_SOURCE=<source/>] \
#   [RUN=<scratch dir>] bash test-dsee-shim.sh
#
# Defaults as test-glibc-shims.sh's; SHIM the file the package ships (targets/nw-zx300/bin), ZX500_DSEE
# the work folder's zx500/dsee (Sony's ZX500 files are never in the tree). Takes about 30 s (real time).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
W=/Volumes/Data/patchman-zx300-work
PM_SOURCE="${PM_SOURCE:-$(cd "$HERE/../../../.." && pwd)}"
SHIM="${SHIM:-$PM_SOURCE/targets/nw-zx300/bin/libpm_dsee.so}"
ZX500_DSEE="${ZX500_DSEE:-$W/zx500/dsee}"
SYSROOT="${SYSROOT:-$W/sysroot-zx300}" RLIB="${RLIB:-$W/zx500/rlib}"
SHIM_DL="${SHIM_DL:-${ZX300_SHIM_DL:-$W/glibc-shims/dl}}"
RUN="${RUN:-$(mktemp -d "${TMPDIR:-/tmp}/dsee-shim-test.XXXXXX")}"
echo "SHIM=$SHIM RUN=$RUN"
export SYSROOT SHIM_DL PM_SOURCE RUN
for f in audio.primary.icx1295.so DseeAi.bin; do [ -e "$ZX500_DSEE/$f" ] || { echo "missing $ZX500_DSEE/$f" >&2; exit 1; }; done
rm -rf "$RUN/data" "$RUN/out"
mkdir -p "$RUN/h/dsee" "$RUN/h/zx500" "$RUN/img" "$RUN/out" "$RUN/data/sony-peq/runtime"
bash "$HERE/build-harness.sh" >/dev/null
cp "$SHIM" "$RUN/h/dsee/libpm_dsee.so"
IMAGE=patchman-a7-glibc-shims:1
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "harness root: the device's /lib is bind-mounted at run time" > "$RUN/img/README"
    printf 'FROM scratch\nCOPY README /README\n' > "$RUN/img/Dockerfile"
    docker build -q --platform linux/arm/v7 -t "$IMAGE" "$RUN/img" >/dev/null
fi
# The container has no /tmp: the state file and the log go to the mounted folders.
docker run --rm --network none --platform linux/arm/v7 -v "$RLIB:/lib:ro" -v "$RUN/h:/h:ro" \
    -v "$ZX500_DSEE:/h/zx500:ro" -v "$RUN/data:/data" -v "$RUN/out:/out" \
    -e LD_PRELOAD=/h/dsee/libpm_dsee.so -e PM_DSEE_HAL=/h/zx500/audio.primary.icx1295.so \
    -e PM_DSEE_MODEL=/h/zx500/DseeAi.bin -e PM_DSEE_LOG=/out/pm-dsee.log -e PM_DSEE_ACTIVE=/data/pm-dsee-active \
    "$IMAGE" /h/dsee-harness dsee | tee "$RUN/out/dsee-harness.txt"
grep -qx 'DSEE SHIM: PASS' "$RUN/out/dsee-harness.txt"
