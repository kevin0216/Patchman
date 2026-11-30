#!/usr/bin/env bash
# Test libpm_dsee.so under qemu with the device's glibc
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
# No /tmp in the container, so state and log go to mounted folders
docker run --rm --network none --platform linux/arm/v7 -v "$RLIB:/lib:ro" -v "$RUN/h:/h:ro" \
    -v "$ZX500_DSEE:/h/zx500:ro" -v "$RUN/data:/data" -v "$RUN/out:/out" \
    -e LD_PRELOAD=/h/dsee/libpm_dsee.so -e PM_DSEE_HAL=/h/zx500/audio.primary.icx1295.so \
    -e PM_DSEE_MODEL=/h/zx500/DseeAi.bin -e PM_DSEE_LOG=/out/pm-dsee.log -e PM_DSEE_ACTIVE=/data/pm-dsee-active \
    "$IMAGE" /h/dsee-harness dsee | tee "$RUN/out/dsee-harness.txt"
grep -qx 'DSEE SHIM: PASS' "$RUN/out/dsee-harness.txt"
