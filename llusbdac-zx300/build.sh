#!/usr/bin/env bash
# Build llusbdac.ko for the NW-ZX300 (run ../wifi-zx300/build.sh modules first)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="${LLUSBDAC_OUT:-/Volumes/Data/patchman-zx300-work/llusbdac}"
IMAGE=patchman-zx300-wifi-build:1
VOLUME=patchman-zx300-wifi-work
CFG="$HERE/../wifi-zx300/device/zx300-proc-config.txt"
mkdir -p "$OUT"

sha256() { if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
CFGSUM="$(sha256 "$CFG")"

docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "no $IMAGE: run ../wifi-zx300/build.sh modules first" >&2; exit 1; }

docker run --rm --platform linux/amd64 -e CFGSUM="$CFGSUM" -v "$HERE/module:/src:ro" -v "$OUT:/out" \
    -v "$VOLUME:/work" "$IMAGE" bash -euo pipefail -c '
K=/work/kernel
[ -x /work/bin/arm-linux-gnueabihf-gcc ] && [ -f "$K/.prepared" ] && [ "$(cat "$K/.prepared")" = "$CFGSUM" ] \
    || { echo "kernel tree not prepared from zx300-proc-config.txt: run ../wifi-zx300/build.sh modules" >&2; exit 1; }
export PATH="/work/bin:$PATH"
M=/work/llusbdac
rm -rf "$M" && mkdir -p "$M" && cp /src/Kbuild /src/*.c /src/*.h "$M/"
make -C "$K" ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf- M="$M" modules >"$M/build.log" 2>&1 || { cat "$M/build.log"; exit 1; }
grep -i "warning" "$M/build.log" | grep -v "modpost: Found\|undefined!$" || true
arm-linux-gnueabihf-strip --strip-debug -o /out/llusbdac.ko "$M/llusbdac.ko"
vm="$(modinfo -F vermagic /out/llusbdac.ko)"
case "$vm" in "3.10.26 SMP preempt mod_unload ARMv7"*) ;; *) echo "wrong vermagic: $vm" >&2; exit 1 ;; esac
arm-linux-gnueabihf-nm -u /out/llusbdac.ko | awk "{print \$2}" | sort >/out/llusbdac.undef
cd /out && sha256sum llusbdac.ko | tee SHA256SUMS
'
