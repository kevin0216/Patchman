#!/usr/bin/env bash
# Build the two preloaded glibc shims for the ZX300's Cortex-A7
set -euo pipefail
SYSROOT=${1:?usage: $0 SYSROOT_LIB OUT_DIR}
OUT=${2:?usage: $0 SYSROOT_LIB OUT_DIR}
HERE="$(cd "$(dirname "$0")" && pwd)"
PM_SOURCE="${PM_SOURCE:-$(cd "$HERE/../../.." && pwd)}"
DL="${ZX300_SHIM_DL:-/Volumes/Data/patchman-zx300-work/glibc-shims/dl}"
LLVM=${LLVM:-/opt/homebrew/opt/llvm/bin}
CC=${CC:-$LLVM/clang}
AR=${AR:-$LLVM/llvm-ar}
if [ -z "${LLD:-}" ]; then
    if command -v ld.lld >/dev/null 2>&1; then LLD="ld.lld"
    else LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld 2>/dev/null | head -1) -flavor gnu"; fi
fi
for f in libc.so.6 libdl.so.2 libpthread.so.0; do
    [ -e "$SYSROOT/$f" ] || { echo "missing $SYSROOT/$f" >&2; exit 1; }
done
SHIM_SRC="$PM_SOURCE/third_party/cinder/cinder-home/src/sony-peq-shim.c"
YEAR_SRC="$PM_SOURCE/src/library/native-years.c"
for f in "$SHIM_SRC" "$YEAR_SRC"; do [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }; done
mkdir -p "$OUT/unstripped" "$DL/debs" "$DL/compiler-rt-23.1.4/arm"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pm-glibc-shims.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

sha256() {  # GNU sha256sum, or shasum (macOS)
    if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
fetch() {  # fetch URL SHA256 FILE (skip if already there)
    [ -f "$3" ] && [ "$(sha256 "$3")" = "$2" ] && return 0
    curl -fsSL --retry 3 -o "$3.part" "$1"
    [ "$(sha256 "$3.part")" = "$2" ] || { echo "SHA-256 mismatch: $1" >&2; rm -f "$3.part"; exit 1; }
    mv "$3.part" "$3"
}

# glibc 2.23 / Linux 4.4 armhf headers (Ubuntu xenial)
POOL=http://archive.ubuntu.com/ubuntu/pool
while read -r p sha; do
    [ -n "$p" ] && fetch "$POOL/$p" "$sha" "$DL/debs/$(basename "$p")"
done <<'EOF'
main/c/cross-toolchain-base/libc6-dev-armhf-cross_2.23-0ubuntu3cross1_all.deb df0d383627fd547f6e5ecf0cb5de01436c81d5f5f58af7a912c55d446e475eaf
main/c/cross-toolchain-base/linux-libc-dev-armhf-cross_4.4.0-18.34cross1_all.deb ecf05d02895ca69d4fb1cc92c89f9e4587c58764a4bbc9d56f09771313b7c924
EOF
# compiler-rt builtins (llvmorg-23.1.4)
CRT_COMMIT=7a941dfb2877a0b8cf30323fefa85ad019e0b0f5
CRT="$DL/compiler-rt-23.1.4"
while read -r p sha; do
    [ -n "$p" ] && fetch "https://raw.githubusercontent.com/llvm/llvm-project/$CRT_COMMIT/compiler-rt/lib/builtins/$p" "$sha" "$CRT/$p"
done <<'EOF'
assembly.h 1bb51fc4748e44a6026c5546fa0526e71e5cf7c5111d46a8bbcd9dcb5c125cef
int_endianness.h ec5175561075845b7b16a92ad5ecdfd42a284de2736dd07e4ca7011b75c37709
int_lib.h a5735bf1bfacecd6cf5785ed19ae62a981ff2f0923c38caa99f4af47f2be57b5
int_math.h ddc3abe104d4500630174d7e0c3190d203c968213eb189097f70aec55a33c352
int_types.h 198552b25faf8a75b077ea145591cd7f6762b7f2712321b18f5e38fee8cc2a1e
int_util.h 63d06198ab720a75c20bfd84be895c2746581b129168bae6201e7384bbb0473b
fp_lib.h cf3a5301c95986a9b392edba32dfe7ac27d3352d266e284e528a09413f84f6cc
udivmoddi4.c e963fd1418909bb0f43603a7846edf568d4c8bae0670bd3b13a3e754a104e2fe
divmoddi4.c f85b721b92892ba571c85b15ad4ed4f59ac51d5a52d551a5a28e7f09a5ba3bfc
fixsfdi.c 78cc6b65fb3b77fb167c6eacca3d0fa150822af1f5fd1545c8d45acf98465a87
fixunssfdi.c 19ca6247d9d5238809d07d74fe6645e585479b4c0229655afc0782e35da3a1cd
arm/aeabi_uldivmod.S 045a68e0261061876ed4a25062e4191cdf9e00036f06f5762b3c563168294684
arm/aeabi_ldivmod.S 9a75fde5bb0e842cfc5a7ed84e0d263754429fb1f0b1791fa169c7176a9f0c14
EOF

# Header setup (kernel first, glibc over it)
for d in linux-libc-dev-armhf-cross_4.4.0-18.34cross1_all libc6-dev-armhf-cross_2.23-0ubuntu3cross1_all; do
    mkdir -p "$WORK/deb/$d"
    (cd "$WORK/deb/$d" && "$AR" x "$DL/debs/$d.deb" && tar -xf data.tar.xz ./usr/arm-linux-gnueabihf/include)
done
SYSINC="$WORK/include"
mkdir -p "$SYSINC"
cp -R "$WORK"/deb/linux-libc-dev-armhf-cross_*/usr/arm-linux-gnueabihf/include/. "$SYSINC/"
cp -R "$WORK"/deb/libc6-dev-armhf-cross_*/usr/arm-linux-gnueabihf/include/. "$SYSINC/"
grep -q '__GLIBC_MINOR__	23' "$SYSINC/features.h" || { echo "not glibc 2.23 headers" >&2; exit 1; }

# Cortex-A7 (MT8590), hard-float like the device libraries
TARGET=(--target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb -O2)

# Builtins (hidden, so nothing is exported)
for s in udivmoddi4.c divmoddi4.c fixsfdi.c fixunssfdi.c arm/aeabi_uldivmod.S arm/aeabi_ldivmod.S; do
    o="$WORK/crt-$(basename "$s").o"
    "$CC" "${TARGET[@]}" -nostdlibinc -isystem "$SYSINC" -I "$CRT" -ffreestanding -fno-builtin -fPIC \
        -fvisibility=hidden -DVISIBILITY_HIDDEN -DCOMPILER_RT_ARMHF_TARGET -fomit-frame-pointer \
        -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections \
        -c "$CRT/$s" -o "$o"
done
"$AR" rcs "$WORK/libpm_rt.a" "$WORK"/crt-*.o

# Same flags as the upstream GCC build
CFLAGS=(-std=gnu17 -nostdlibinc -isystem "$SYSINC" -D_FORTIFY_SOURCE=2 -fPIC -fno-stack-protector
    -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections
    -fno-builtin-bcmp -fvisibility=default -Wall -Wextra -Wno-unused-parameter -Werror)
build_clib() { # FILE SONAME|- SOURCE [DEFINE...]
    local file=$1 soname=$2 src=$3; shift 3
    "$CC" "${TARGET[@]}" "${CFLAGS[@]}" "$@" -c "$src" -o "$WORK/$file.o"
    local so=(); [ "$soname" = - ] || so=(-soname "$soname")
    # NEEDED order as upstream: libc, libdl, libpthread
    for strip in no yes; do
        local dest="$OUT/unstripped/$file" s=()
        [ $strip = yes ] && { dest="$OUT/$file"; s=(-s); }
        # shellcheck disable=SC2086
        $LLD -m armelf_linux_eabi -shared ${so[@]+"${so[@]}"} --gc-sections --as-needed --build-id=none --hash-style=both \
            -z noexecstack -z now ${s[@]+"${s[@]}"} --exclude-libs ALL -o "$dest" "$WORK/$file.o" "$WORK/libpm_rt.a" \
            "$SYSROOT/libc.so.6" "$SYSROOT/libdl.so.2" "$SYSROOT/libpthread.so.0"
    done
    # Every import must come from the device's glibc
    local bad
    bad=$("$LLVM/llvm-readelf" --dyn-syms "$OUT/$file" | awk '$7=="UND" && $8!="" && $8!~/@GLIBC_2\.(4|17)$/ && $8!="__tls_get_addr"{print $8}')
    [ -z "$bad" ] || { echo "$file: imports not from the device's glibc: $bad" >&2; exit 1; }
    "$LLVM/llvm-readelf" -A "$OUT/unstripped/$file" | grep -q 'Value: cortex-a7' || { echo "$file: not built for cortex-a7" >&2; exit 1; }
    echo "built $OUT/$file ($(wc -c < "$OUT/$file" | tr -d ' ') bytes, sha256 $(sha256 "$OUT/$file"))"
}
build_clib libsony_peq.so libsony_peq.so "$SHIM_SRC" \
    '-DCINDER_MONO_DIR="/data/sony-peq/runtime"' '-DCINDER_MONO_DATA="/data/sony-peq/state"'
build_clib libalbum_years.so - "$YEAR_SRC"
