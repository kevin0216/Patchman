#!/bin/sh
# Build the Nextman Lite helpers and preload libraries for the NW-ZX300 (no ARM SDK needed)
set -eu
SYSROOT=$1
OUT=$2
HERE="$(cd "$(dirname "$0")" && pwd)"
CXX=${CXX:-/opt/homebrew/opt/llvm/bin/clang++}
if [ -z "${LLD:-}" ]; then
    if command -v ld.lld >/dev/null 2>&1; then LLD="ld.lld"
    else LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld 2>/dev/null | head -1) -flavor gnu"; fi
fi
for f in ld-linux-armhf.so.3 libc.so.6 libm.so.6 libpthread.so.0 libc++.so.1 libpstcore.so libMediaStoreServiceClient.so libsqlite3.so libdl.so.2; do
    [ -e "$SYSROOT/$f" ] || { echo "missing $SYSROOT/$f" >&2; exit 1; }
done
mkdir -p "$OUT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pm-native.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
RUNPATH=/system/vendor/sony/lib     # DT_RUNPATH
build() { # NAME LIBRARY...
    # Cortex-A7 (MT8590), hard-float like the device libraries
    "$CXX" --target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mthumb -mfloat-abi=hard -mfpu=neon-vfpv4 \
        -std=c++11 -O2 -ffreestanding -nostdinc++ -fno-exceptions -fno-rtti -fno-unwind-tables \
        -fno-asynchronous-unwind-tables -fno-stack-protector -fno-pic -fno-ident -ffunction-sections \
        -Wall -Wextra -Wno-unused-parameter -Werror \
        -c "$HERE/$1.cpp" -o "$WORK/$1.o"
    # shellcheck disable=SC2086
    $LLD -m armelf_linux_eabi --dynamic-linker=/lib/ld-linux-armhf.so.3 -e _start --no-pie \
        --gc-sections --as-needed --build-id=none --hash-style=both -z noexecstack -s \
        ${RUNPATH:+-rpath "$RUNPATH"} -rpath-link "$SYSROOT" -L "$SYSROOT" \
        -o "$OUT/$1" "$WORK/$1.o" $(shift; for l in "$@"; do printf '%s ' "$SYSROOT/$l"; done) "$SYSROOT/libpstcore.so" "$SYSROOT/libc++.so.1" \
        "$SYSROOT/libpthread.so.0" "$SYSROOT/libc.so.6"
    echo "built $OUT/$1 ($(wc -c < "$OUT/$1" | tr -d ' ') bytes)"
}
build_lib() { # NAME [LIBRARY...]
    "$CXX" --target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mthumb -mfloat-abi=hard -mfpu=neon-vfpv4 \
        -std=c++11 -O2 -ffreestanding -nostdinc++ -fno-exceptions -fno-rtti -fno-unwind-tables \
        -fno-asynchronous-unwind-tables -fno-stack-protector -fPIC -fno-ident -ffunction-sections \
        -fvisibility=default -Wall -Wextra -Wno-unused-parameter -Werror \
        -c "$HERE/$1.cpp" -o "$WORK/$1.o"
    # shellcheck disable=SC2086
    $LLD -m armelf_linux_eabi -shared -soname "libpm_$1.so" --gc-sections --as-needed --build-id=none --hash-style=both \
        -z noexecstack -z now -s -L "$SYSROOT" -o "$OUT/libpm_$1.so" "$WORK/$1.o" \
        $(shift; for l in "$@"; do printf '%s ' "$SYSROOT/$l"; done) "$SYSROOT/libdl.so.2" "$SYSROOT/libpthread.so.0" "$SYSROOT/libc.so.6"
    echo "built $OUT/libpm_$1.so ($(wc -c < "$OUT/libpm_$1.so" | tr -d ' ') bytes)"
}
# pmswipe test tool (never shipped, build it outside bin/)
if [ "${3:-}" = pmswipe ]; then build pmswipe; exit 0; fi
build listsearch libMediaStoreServiceClient.so libsqlite3.so
build llusbdac   # llusbdac.ko loader (setuid root)
# glibc only, no RUNPATH (pmsplash runs in the recovery ramdisk)
RUNPATH=
build pmsplash libm.so.6 libc.so.6
build pmboost libc.so.6
build pmkeep libc.so.6
RUNPATH=/system/vendor/sony/lib
build_lib apphook
build_lib dseeoff           # no DSEE (in SoundServiceFw)
build_lib usbawake          # stay awake on USB (in UsbMgrServiceFw)
