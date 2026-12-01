#!/bin/sh
# Build the NW-ZX300 helpers (btrx, listsearch, sstrack, pmlevel, llusbdac, pmsplash, pmboost, pmnfc, libpm_apphook.so, libpm_dsee.so) without an ARM SDK.
#
#   sh source/targets/nw-zx300/native/build.sh SYSROOT_LIB OUT_DIR
#
# SYSROOT_LIB: a folder with the device's own libraries, from Walkman One for
# ZX300: /lib of the boot ramdisk (glibc 2.23, ld-linux-armhf.so.3, libc++) plus
# /lib (libsqlite3.so) and /vendor/sony/lib of the system image
# (docs/ZX300-PORT.md shows how to extract them). Nothing from those libraries is copied into the output.
#
# PM_CXXFLAGS: extra compiler options for every helper (tools/make-zx300.sh passes a local
# build's -D options; none for the public build).
#
# Tools: an LLVM clang with the ARM target (Homebrew "llvm") and an LLD linker
# (ld.lld, or rust-lld from a Rust install). Override with CXX= and LLD=.
set -eu
SYSROOT=$1
OUT=$2
HERE="$(cd "$(dirname "$0")" && pwd)"
CXX=${CXX:-/opt/homebrew/opt/llvm/bin/clang++}
if [ -z "${LLD:-}" ]; then
    if command -v ld.lld >/dev/null 2>&1; then LLD="ld.lld"
    else LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld 2>/dev/null | head -1) -flavor gnu"; fi
fi
for f in ld-linux-armhf.so.3 libc.so.6 libm.so.6 libpthread.so.0 libc++.so.1 libpstcore.so libBtPlayerService.so libMediaStoreServiceClient.so libsqlite3.so libSoundService.so libdl.so.2 libAudioAnalyzerServiceClient.so; do
    [ -e "$SYSROOT/$f" ] || { echo "missing $SYSROOT/$f" >&2; exit 1; }
done
mkdir -p "$OUT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pm-native.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
RUNPATH=/system/vendor/sony/lib     # where a helper's libraries are looked for first (DT_RUNPATH)
build() { # NAME LIBRARY...
    # Cortex-A7 (MT8590): hardware divide, VFPv4/NEON, hard-float ABI like the device libraries.
    "$CXX" --target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mthumb -mfloat-abi=hard -mfpu=neon-vfpv4 \
        -std=c++11 -O2 -ffreestanding -nostdinc++ -fno-exceptions -fno-rtti -fno-unwind-tables \
        -fno-asynchronous-unwind-tables -fno-stack-protector -fno-pic -fno-ident -ffunction-sections \
        -Wall -Wextra -Wno-unused-parameter -Werror ${PM_CXXFLAGS:-} \
        -c "$HERE/$1.cpp" -o "$WORK/$1.o"
    # shellcheck disable=SC2086
    $LLD -m armelf_linux_eabi --dynamic-linker=/lib/ld-linux-armhf.so.3 -e _start --no-pie \
        --gc-sections --as-needed --build-id=none --hash-style=both -z noexecstack -s \
        ${RUNPATH:+-rpath "$RUNPATH"} -rpath-link "$SYSROOT" -L "$SYSROOT" \
        -o "$OUT/$1" "$WORK/$1.o" $(shift; for l in "$@"; do printf '%s ' "$SYSROOT/$l"; done) "$SYSROOT/libpstcore.so" "$SYSROOT/libc++.so.1" \
        "$SYSROOT/libpthread.so.0" "$SYSROOT/libc.so.6"
    echo "built $OUT/$1 ($(wc -c < "$OUT/$1" | tr -d ' ') bytes)"
}
build_lib() { # NAME [LIBRARY...]: a library preloaded into a Sony process (glibc only; Qt is looked up with dlsym)
    "$CXX" --target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mthumb -mfloat-abi=hard -mfpu=neon-vfpv4 \
        -std=c++11 -O2 -ffreestanding -nostdinc++ -fno-exceptions -fno-rtti -fno-unwind-tables \
        -fno-asynchronous-unwind-tables -fno-stack-protector -fPIC -fno-ident -ffunction-sections \
        -fvisibility=default -Wall -Wextra -Wno-unused-parameter -Werror ${PM_CXXFLAGS:-} \
        -c "$HERE/$1.cpp" -o "$WORK/$1.o"
    # shellcheck disable=SC2086
    $LLD -m armelf_linux_eabi -shared -soname "libpm_$1.so" --gc-sections --as-needed --build-id=none --hash-style=both \
        -z noexecstack -z now -s -L "$SYSROOT" -o "$OUT/libpm_$1.so" "$WORK/$1.o" \
        $(shift; for l in "$@"; do printf '%s ' "$SYSROOT/$l"; done) "$SYSROOT/libdl.so.2" "$SYSROOT/libpthread.so.0" "$SYSROOT/libc.so.6"
    echo "built $OUT/libpm_$1.so ($(wc -c < "$OUT/libpm_$1.so" | tr -d ' ') bytes)"
}
# r41: pmswipe (pmswipe.cpp), the test-session measurement tool, never shipped: built alone and only on request,
# `sh build.sh SYSROOT_LIB OUT_DIR pmswipe`, with OUT_DIR outside bin/.
if [ "${3:-}" = pmswipe ]; then build pmswipe; exit 0; fi
build btrx libBtPlayerService.so
build listsearch libMediaStoreServiceClient.so libsqlite3.so
build sstrack libSoundService.so
build pmlevel libAudioAnalyzerServiceClient.so libm.so.6   # r39: levels after Sony's sound processing (pmlevel.cpp)
build llusbdac   # r40: loads llusbdac.ko (llusbdac-zx300/) for Sony's USB DAC mode; installed setuid root
# r42: the Nextman boot splash, made from the player's own LOGO partition (pmsplash.cpp). install.sh runs it in
# Sony's updater, whose /lib (the recovery ramdisk's) has glibc only: it has zlib built in and no RUNPATH, and
# libc comes before build()'s own list, so malloc, open, read, write, close and fsync are libc's, not
# libpstcore's or libpthread's, and it needs only libm and libc.
RUNPATH=
build pmsplash libm.so.6 libc.so.6
# r42: pmboost (pmboost.cpp), the CPU's floor at the top while the screen is touched; setuid root, so
# glibc only and no RUNPATH (it leaves root at once).
build pmboost libc.so.6
# r43: pmnfc (pmnfc.cpp), the card emulator's bridge and card-file tool; glibc only, no RUNPATH.
build pmnfc libc.so.6
RUNPATH=/system/vendor/sony/lib
build_lib apphook
build_lib dsee libm.so.6     # preloaded into SoundServiceFw: DSEE Ultimate (dsee.cpp)
build_lib usbawake          # preloaded into Sony's UsbMgrServiceFw: awake while a computer is connected (usbawake.cpp)
build_lib nfcemu            # r43: preloaded into Sony's NfcService: the card emulator's FeliCa answers (nfcemu.cpp)
