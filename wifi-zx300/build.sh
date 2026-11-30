#!/usr/bin/env bash
# Build Wi-Fi for the NW-ZX300 from Sony's GPL kernel source
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${ZX300_WIFI_WORK:-/Volumes/Data/patchman-zx300-work/wifi}"
DL="$WORK/dl"; OUT="$WORK/out"
WHAT="${1:-all}"
IMAGE_BASE=ubuntu:22.04@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb
IMAGE=patchman-zx300-wifi-build:1
VOLUME=patchman-zx300-wifi-work
mkdir -p "$DL/kernel" "$DL/debs" "$DL/musl" "$DL/src" "$OUT"

sha256() {  # GNU sha256sum, or shasum (macOS sha256sum takes other options)
    if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
fetch() {  # fetch URL SHA256 DIR: download unless that hash is already there
    local f; f="$3/$(basename "$1")"
    [ -f "$f" ] && [ "$(sha256 "$f")" = "$2" ] && return 0
    curl -fsSL --retry 3 -o "$f" "$1"
    [ "$(sha256 "$f")" = "$2" ] || { echo "SHA-256 mismatch: $f" >&2; exit 1; }
}

# Sony's GPL release for the NW-ZX300 (oss.sony.net/Products/Linux/Audio/NW-ZX300.html)
fetch https://prodgpl.blob.core.windows.net/download/Audio/NW-ZX300/linux-kernel-3.10.26.tar.gz \
      9ca98ce647656fdc3d8da3d5fdfb9353ac6d230f47e5ff962d244fe060a03442 "$DL/kernel"
POOL=http://archive.ubuntu.com/ubuntu/pool
while read -r p sha; do
    [ -n "$p" ] && fetch "$POOL/$p" "$sha" "$DL/debs"
done <<'EOF'
universe/g/gcc-4.9-cross/gcc-4.9-arm-linux-gnueabihf_4.9.3-13ubuntu2cross1_amd64.deb 920d07f97bdba8703aa4e2162ae8cab03110409435fbdf3a574e6f27bf9bd4b0
universe/g/gcc-4.9-cross/gcc-4.9-arm-linux-gnueabihf-base_4.9.3-13ubuntu2cross1_amd64.deb 5f7cb56ee634d3cf62400683f5d00162eff5605cbdf1ba0281e404ddac8a2c9e
universe/g/gcc-4.9-cross/cpp-4.9-arm-linux-gnueabihf_4.9.3-13ubuntu2cross1_amd64.deb 8dbd377e413e993b0f0f4e6218b957bdcac8bdbe2fa4a04ecedcfc36b53f1ea0
universe/g/gcc-4.9-cross/libgcc-4.9-dev-armhf-cross_4.9.3-13ubuntu2cross1_all.deb 48ae26ea9c44bca5484f4fe989a01259cc1d871966d58ca3db74cfb23c65b45b
main/i/isl/libisl15_0.16.1-1_amd64.deb 842d832c28ded8725303ef42e81ff3b190371ab1f0617196a5290adf91e3a60d
main/m/mpfr4/libmpfr4_3.1.4-1_amd64.deb 3973a97387bbe0e8a775995c22861d8478edee2a594e8117970f635de25b2c8a
EOF
if [ "$WHAT" != modules ]; then
    # musl.cc's x86_64-hosted ARM cross compiler (GCC 11), hash matches musl.cc's SHA512SUMS
    fetch https://musl.cc/arm-linux-musleabihf-cross.tgz \
          11e155a090789c854afb5d91e57c81f441ccdb92f7f277789c3a6d5884a68e58 "$DL/musl"
    # Same versions and hashes as Cinder's wifi/build-userland.sh
    fetch https://www.openssl.org/source/openssl-3.5.9.tar.gz 603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a "$DL/src"
    fetch https://w1.fi/releases/wpa_supplicant-2.12.tar.gz 08e23937e16d0155e55cab2b51f51fbe10d80a1aa91c4e15442645059b737ef6 "$DL/src"
    fetch https://github.com/thom311/libnl/releases/download/libnl3_7_0/libnl-3.7.0.tar.gz 9fe43ccbeeea72c653bdcf8c93332583135cda46a79507bfd0a483bb57f65939 "$DL/src"
    fetch https://mirrors.edge.kernel.org/pub/software/network/iw/iw-5.19.tar.xz f167bbe947dd53bb9ebc0c1dcef5db6ad73ac1d6084f2c6f9376c5c360cc4d4e "$DL/src"
    LIBNL_TINY_COMMIT=40493a655d8caa2ccf5206dde1e733abe2920432
    [ -d "$DL/src/libnl-tiny" ] || git clone -q https://github.com/openwrt/libnl-tiny.git "$DL/src/libnl-tiny"
    git -C "$DL/src/libnl-tiny" -c advice.detachedHead=false checkout -q "$LIBNL_TINY_COMMIT"
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 || docker build --platform linux/amd64 -t "$IMAGE" - <<EOF
FROM $IMAGE_BASE
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    make gcc libc6-dev bc perl binutils-arm-linux-gnueabihf kmod xz-utils file bison flex \
    pkg-config patch ca-certificates python3 && rm -rf /var/lib/apt/lists/*
EOF

run() {  # run SCRIPT [DOCKER-ARGS...]: folder read-only at /src, downloads at /dl
    local s="$1"; shift
    docker run --rm --platform linux/amd64 -v "$HERE:/src:ro" -v "$DL:/dl:ro" -v "$OUT:/out" \
        -v "$VOLUME:/work" "$@" "$IMAGE" bash "/src/container/$s"
}
userland() {  # Cortex-A7 musl sysroot first (kept when current), then the programs
    local a7=()   # host sysroot (MUSL_A7_SYSROOT) instead of the volume's
    [ -z "${MUSL_A7_SYSROOT:-}" ] || a7=(-v "$MUSL_A7_SYSROOT:/musl-a7:ro" -e A7_SYSROOT=/musl-a7)
    ZX300_WIFI_WORK="$WORK" "$HERE/build-musl-a7.sh" && run userland.sh ${a7[@]+"${a7[@]}"}
}
case "$WHAT" in
    modules) run modules.sh ;;
    userland) userland ;;
    all) run modules.sh; userland ;;
    *) echo "usage: $0 [modules|userland|all]" >&2; exit 2 ;;
esac
