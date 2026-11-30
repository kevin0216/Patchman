#!/usr/bin/env bash
# Compare old and new libsony_peq.so / libalbum_years.so under qemu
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
