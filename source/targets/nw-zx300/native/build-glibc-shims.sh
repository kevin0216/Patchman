#!/usr/bin/env bash
# build-glibc-shims.sh — the two glibc libraries Patchman preloads into Sony processes, built for
# the NW-ZX300's CPU (MediaTek MT8590: Cortex-A7, Thumb-2, NEON/VFPv4, hardware divide) instead of
# the generic ARMv7 (VFPv3-D16, software divide) of the upstream v1.5.1 release:
#
#   libsony_peq.so      "shim"       third_party/cinder/cinder-home/src/sony-peq-shim.c, preloaded
#                                    into SoundServiceFw (PEQ, crossfeed, ReplayGain, soundscapes)
#   libalbum_years.so   "year-shim"  src/library/native-years.c, preloaded into the player (album
#                                    sort orders)
#
#   bash source/targets/nw-zx300/native/build-glibc-shims.sh SYSROOT_LIB OUT_DIR
#
# SYSROOT_LIB: the device's libraries, as for build.sh (libc.so.6, libdl.so.2, libpthread.so.0 of
# glibc 2.23). Nothing from them is copied into the output; they are only linked against.
# OUT_DIR gets libsony_peq.so and libalbum_years.so (stripped, to ship) and unstripped/ (the same
# links with symbols, for llvm-readelf/objdump).
#
# The sources and their compile-time definitions are exactly those of the release (docs/BUILD.md:
# CINDER_MONO_DIR and CINDER_MONO_DATA for the PEQ shim; none for the year shim). What changes is
# the code generation: Cortex-A7, NEON-VFPv4, Thumb-2, hard float.
#
# Tools: Homebrew LLVM clang (CC=) and an LLD linker (ld.lld, or rust-lld from a Rust install;
# LLD=). The C sources need glibc headers; the device has none, so the headers of the same glibc
# (2.23, Ubuntu 16.04's armhf cross package) are downloaded. The few compiler helper functions
# the code needs (64-bit division, float to 64-bit integer) come from LLVM's compiler-rt at the
# same release as Homebrew's clang, compiled here for the Cortex-A7 and linked in hidden.
# Every download is pinned by SHA-256 and kept in $ZX300_SHIM_DL.
#
# Target flags: --target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb
# -O2 (TARGET below), linked by LLD with -z now, --gc-sections, --hash-style=both, -s.
#
# Verify: the build is reproducible with the same clang (Homebrew LLVM 23.1.4) and LLD, so OUT_DIR's
# files must equal what the package ships, bin/upstream/libsony_peq.so (587e7b08...) and
# bin/upstream/libalbum_years.so (04095925...) (overlay.json members 'shim' and 'year-shim'); the
# script itself refuses imports that are not GLIBC_2.4/2.17 and a Tag_CPU_name other than cortex-a7.
# Behaviour, old (v1.5.1) vs new under qemu with the device's glibc: targets/nw-zx300/tests/glibc-shims/
# test-glibc-shims.sh (bit-exact PCM through every effect, the year shim's sort orders) and
# compare-elf.sh OLD NEW (exports, imports, NEEDED, SONAME, strings). The boot guard pins the PEQ shim
# (patches/boot-guard.json, from bin/upstream/): after a rebuild run make-patches.py, then pin-zx300.py.
#
#   ZX300_SHIM_DL   where downloads are kept   (default /Volumes/Data/patchman-zx300-work/glibc-shims/dl)
#   PM_SOURCE       the Patchman source tree   (default: three folders up from this script)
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
fetch() {  # fetch URL SHA256 FILE: download unless FILE with that hash is already there
    [ -f "$3" ] && [ "$(sha256 "$3")" = "$2" ] && return 0
    curl -fsSL --retry 3 -o "$3.part" "$1"
    [ "$(sha256 "$3.part")" = "$2" ] || { echo "SHA-256 mismatch: $1" >&2; rm -f "$3.part"; exit 1; }
    mv "$3.part" "$3"
}

# glibc 2.23 and Linux 4.4 UAPI headers for armhf: Ubuntu 16.04 (xenial) main, source package
# cross-toolchain-base 10ubuntu1. The hashes are the ones in xenial's main/binary-amd64/Packages.xz,
# whose own hash is in xenial's InRelease, signed by the Ubuntu Archive Automatic Signing Key
# (2012, RSA 790BC7277767219C42C86F933B4FE6ACC0B21F32); checked with gpgv 2026-11-30.
POOL=http://archive.ubuntu.com/ubuntu/pool
while read -r p sha; do
    [ -n "$p" ] && fetch "$POOL/$p" "$sha" "$DL/debs/$(basename "$p")"
done <<'EOF'
main/c/cross-toolchain-base/libc6-dev-armhf-cross_2.23-0ubuntu3cross1_all.deb df0d383627fd547f6e5ecf0cb5de01436c81d5f5f58af7a912c55d446e475eaf
main/c/cross-toolchain-base/linux-libc-dev-armhf-cross_4.4.0-18.34cross1_all.deb ecf05d02895ca69d4fb1cc92c89f9e4587c58764a4bbc9d56f09771313b7c924
EOF
# compiler-rt builtins from llvm-project tag llvmorg-23.1.4 (commit 7a941dfb, the tag signed by
# the release manager and verified by GitHub); each file's git blob id was checked against the
# tag's tree when these hashes were taken (2026-11-30).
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

# The headers, unpacked here (a .deb is an ar archive around data.tar.xz): the kernel's first, then
# glibc's over them, as they sit in /usr/arm-linux-gnueabihf/include on Ubuntu.
for d in linux-libc-dev-armhf-cross_4.4.0-18.34cross1_all libc6-dev-armhf-cross_2.23-0ubuntu3cross1_all; do
    mkdir -p "$WORK/deb/$d"
    (cd "$WORK/deb/$d" && "$AR" x "$DL/debs/$d.deb" && tar -xf data.tar.xz ./usr/arm-linux-gnueabihf/include)
done
SYSINC="$WORK/include"
mkdir -p "$SYSINC"
cp -R "$WORK"/deb/linux-libc-dev-armhf-cross_*/usr/arm-linux-gnueabihf/include/. "$SYSINC/"
cp -R "$WORK"/deb/libc6-dev-armhf-cross_*/usr/arm-linux-gnueabihf/include/. "$SYSINC/"
grep -q '__GLIBC_MINOR__	23' "$SYSINC/features.h" || { echo "not glibc 2.23 headers" >&2; exit 1; }

# Cortex-A7 (MT8590): hardware divide, VFPv4/NEON, Thumb-2, hard-float ABI like the device libraries.
TARGET=(--target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb -O2)

# compiler-rt, as its own CMake build compiles the builtins for an armhf target: freestanding,
# hidden (so nothing of it is exported from the libraries), COMPILER_RT_ARMHF_TARGET.
for s in udivmoddi4.c divmoddi4.c fixsfdi.c fixunssfdi.c arm/aeabi_uldivmod.S arm/aeabi_ldivmod.S; do
    o="$WORK/crt-$(basename "$s").o"
    "$CC" "${TARGET[@]}" -nostdlibinc -isystem "$SYSINC" -I "$CRT" -ffreestanding -fno-builtin -fPIC \
        -fvisibility=hidden -DVISIBILITY_HIDDEN -DCOMPILER_RT_ARMHF_TARGET -fomit-frame-pointer \
        -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections \
        -c "$CRT/$s" -o "$o"
done
"$AR" rcs "$WORK/libpm_rt.a" "$WORK"/crt-*.o

# The libraries: hosted C against glibc 2.23's headers. The release was built with Ubuntu's GCC,
# whose defaults put in _FORTIFY_SOURCE (its __*_chk imports) and no stack protector (it imports no
# __stack_chk_fail); the same here. -fno-builtin-bcmp keeps memcmp a memcmp, as in the release.
CFLAGS=(-std=gnu17 -nostdlibinc -isystem "$SYSINC" -D_FORTIFY_SOURCE=2 -fPIC -fno-stack-protector
    -fno-unwind-tables -fno-asynchronous-unwind-tables -fno-ident -ffunction-sections -fdata-sections
    -fno-builtin-bcmp -fvisibility=default -Wall -Wextra -Wno-unused-parameter -Werror)
build_clib() { # FILE SONAME|- SOURCE [DEFINE...]
    local file=$1 soname=$2 src=$3; shift 3
    "$CC" "${TARGET[@]}" "${CFLAGS[@]}" "$@" -c "$src" -o "$WORK/$file.o"
    local so=(); [ "$soname" = - ] || so=(-soname "$soname")
    # libc first, then libdl and libpthread: the order (and so the NEEDED order) of the release.
    for strip in no yes; do
        local dest="$OUT/unstripped/$file" s=()
        [ $strip = yes ] && { dest="$OUT/$file"; s=(-s); }
        # shellcheck disable=SC2086
        $LLD -m armelf_linux_eabi -shared ${so[@]+"${so[@]}"} --gc-sections --as-needed --build-id=none --hash-style=both \
            -z noexecstack -z now ${s[@]+"${s[@]}"} --exclude-libs ALL -o "$dest" "$WORK/$file.o" "$WORK/libpm_rt.a" \
            "$SYSROOT/libc.so.6" "$SYSROOT/libdl.so.2" "$SYSROOT/libpthread.so.0"
    done
    # Every import must have come from the device's glibc (an unversioned one would be a symbol
    # the device does not have, found only when the library is loaded); __tls_get_addr is ld.so's.
    local bad
    bad=$("$LLVM/llvm-readelf" --dyn-syms "$OUT/$file" | awk '$7=="UND" && $8!="" && $8!~/@GLIBC_2\.(4|17)$/ && $8!="__tls_get_addr"{print $8}')
    [ -z "$bad" ] || { echo "$file: imports not from the device's glibc: $bad" >&2; exit 1; }
    "$LLVM/llvm-readelf" -A "$OUT/unstripped/$file" | grep -q 'Value: cortex-a7' || { echo "$file: not built for cortex-a7" >&2; exit 1; }
    echo "built $OUT/$file ($(wc -c < "$OUT/$file" | tr -d ' ') bytes, sha256 $(sha256 "$OUT/$file"))"
}
build_clib libsony_peq.so libsony_peq.so "$SHIM_SRC" \
    '-DCINDER_MONO_DIR="/data/sony-peq/runtime"' '-DCINDER_MONO_DATA="/data/sony-peq/state"'
build_clib libalbum_years.so - "$YEAR_SRC"
