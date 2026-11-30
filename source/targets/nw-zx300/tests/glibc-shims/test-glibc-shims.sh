#!/usr/bin/env bash
# test-glibc-shims.sh — old (v1.5.1 release) against new (build-glibc-shims.sh) libsony_peq.so and
# libalbum_years.so, under qemu with the device's own glibc, no device needed:
#
#   * PEQ shim: identical deterministic PCM (sweep + noise + full-scale bursts + impulse + silence)
#     through the jack hooks (S16_LE, S24_LE, S24_3LE, S32_LE; 1 and 2 channels; 44.1/48/96 kHz)
#     with every effect alone and together (headphone EQ from Cinder's fixture and an 8-section
#     profile with preamp, a mid-stream profile change, mono, crossfeed, ReplayGain ramps,
#     soundscapes), DSD-over-PCM and FLOAT_LE (must pass untouched), the Bluetooth transmitter socket
#     (handshake, frames split across writes, write/send/sendto/writev/sendmsg) and
#     FilterChain::Create pass-through; outputs and the shim's own log compared byte for byte.
#   * Year shim: the repository's tests/native-order-driver.c and tests/sorting.c checks against the
#     DEVICE build (Sony's real libMediaStoreServiceClient.so supplies IdList::GetCount and the vtable
#     the shim verifies), plus 1000 albums in four orders checked against a reference.
#
#   [OLD=<dir with shim, year-shim>] [NEW=<dir with libsony_peq.so, libalbum_years.so>] \
#   [SYSROOT=<device libs>] [RLIB=<device /lib>] [ROOTFS=<device rootfs>] [SHIM_DL=<build-glibc-shims.sh downloads>] \
#   [PM_SOURCE=<source/>] [RUN=<scratch dir>] bash test-glibc-shims.sh [bench]
#
# Defaults: OLD the v1.5.1 payload members in /Volumes/Data/patchman-zx300-work/bundle, NEW the files the
# package ships (targets/nw-zx300/bin/upstream), the work folder's sysroot-zx300, zx500/rlib and
# zx300-rootfs, SHIM_DL as build-glibc-shims.sh's, RUN a new temporary folder (kept, for the evidence).
# It ends with compare.py's OVERALL PASS or FAIL; the full run takes 1-10+ minutes (qemu).
# Docker runs linux/arm/v7 through qemu binfmt; the image is an empty scratch image (the device's
# /lib and libraries are bind-mounted read-only), so nothing is pulled.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
W=/Volumes/Data/patchman-zx300-work
PM_SOURCE="${PM_SOURCE:-$(cd "$HERE/../../../.." && pwd)}"
OLD="${OLD:-$W/bundle}" NEW="${NEW:-$PM_SOURCE/targets/nw-zx300/bin/upstream}"
SYSROOT="${SYSROOT:-$W/sysroot-zx300}" RLIB="${RLIB:-$W/zx500/rlib}" ROOTFS="${ROOTFS:-$W/zx300-rootfs}"
SHIM_DL="${SHIM_DL:-${ZX300_SHIM_DL:-$W/glibc-shims/dl}}"
RUN="${RUN:-$(mktemp -d "${TMPDIR:-/tmp}/glibc-shims-test.XXXXXX")}"
echo "OLD=$OLD NEW=$NEW RUN=$RUN"
export SYSROOT RLIB ROOTFS SHIM_DL PM_SOURCE RUN
mkdir -p "$RUN/h/eq" "$RUN/h/old" "$RUN/h/new" "$RUN/h/sony" "$RUN/h/syslib" "$RUN/img"
bash "$HERE/build-harness.sh" >/dev/null
python3 -I "$HERE/gen-eq8.py" "$RUN/h/eq/eq8.txt"
cp "$PM_SOURCE/third_party/cinder/cinder-home/tools/hpeq_fixture.txt" "$RUN/h/eq/"
python3 -I "$HERE/gen-years.py" "$RUN/h/years" >/dev/null
cp "$OLD/shim" "$RUN/h/old/libsony_peq.so"; cp "$OLD/year-shim" "$RUN/h/old/libalbum_years.so"
cp "$NEW/libsony_peq.so" "$NEW/libalbum_years.so" "$RUN/h/new/"
if ! docker image inspect patchman-a7-glibc-shims:1 >/dev/null 2>&1; then
    echo "harness root: the device's /lib is bind-mounted at run time" > "$RUN/img/README"
    printf 'FROM scratch\nCOPY README /README\n' > "$RUN/img/Dockerfile"
    docker build -q --platform linux/arm/v7 -t patchman-a7-glibc-shims:1 "$RUN/img" >/dev/null
fi
if [ "${1:-}" = bench ]; then bash "$HERE/run-compare.sh" bench; exit 0; fi
rm -rf "$RUN/out"
bash "$HERE/run-compare.sh"
python3 -I "$HERE/compare.py" "$RUN/out" "$RUN/h/years"
