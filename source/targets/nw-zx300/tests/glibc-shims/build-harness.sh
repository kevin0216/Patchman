#!/usr/bin/env bash
# build-harness.sh: the ARM (glibc 2.23) test programs and stand-in libraries for the old/new shim
# comparison, into $RUN/h. Needs the glibc 2.23 headers/crt files and compiler-rt sources that
# build-glibc-shims.sh downloads (unpacked here from the same pinned .debs). Sources: peq-harness.c,
# years-harness.c (the checks of source/tests/native-order-driver.c and sorting.c, adapted), dsee-harness.c
# (r41, run by test-dsee-shim.sh) and the asound/ssfw/msc stubs here; flags as the shims': clang --target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mfpu=neon-vfpv4
# -mfloat-abi=hard -mthumb -O2, linked by rust-lld against the device's glibc. Run by test-glibc-shims.sh,
# whose OVERALL PASS is the check.
#
#   SHIM_DL=<downloads> SYSROOT=<device libs> PM_SOURCE=<source/> RUN=<dir> bash build-harness.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${SHIM_DL:?}" "${SYSROOT:?}" "${PM_SOURCE:?}" "${RUN:?}"
LLVM=${LLVM:-/opt/homebrew/opt/llvm/bin}
CC=$LLVM/clang
LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld | head -1) -flavor gnu"
W="$RUN/build"; H="$RUN/h"
rm -rf "$W"; mkdir -p "$W" "$H/lib"
for d in linux-libc-dev-armhf-cross_4.4.0-18.34cross1_all libc6-dev-armhf-cross_2.23-0ubuntu3cross1_all; do
    mkdir -p "$W/deb/$d"; (cd "$W/deb/$d" && "$LLVM/llvm-ar" x "$SHIM_DL/debs/$d.deb" && tar -xf data.tar.xz)
done
INC="$W/include"; mkdir -p "$INC"
cp -R "$W"/deb/linux-libc-dev*/usr/arm-linux-gnueabihf/include/. "$INC/"
cp -R "$W"/deb/libc6-dev*/usr/arm-linux-gnueabihf/include/. "$INC/"
CRTLIB=$(echo "$W"/deb/libc6-dev*/usr/arm-linux-gnueabihf/lib)
T=(--target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb -O2)
C=(-std=gnu17 -nostdlibinc -isystem "$INC" -I "$HERE" -I "$PM_SOURCE/src/library" -fno-stack-protector -Wall -Wextra -Werror)
CRT="$SHIM_DL/compiler-rt-23.1.4"
for s in udivmoddi4.c divmoddi4.c fixsfdi.c fixunssfdi.c arm/aeabi_uldivmod.S arm/aeabi_ldivmod.S; do
    "$CC" "${T[@]}" -nostdlibinc -isystem "$INC" -I "$CRT" -ffreestanding -fno-builtin -fPIC -fvisibility=hidden \
        -DVISIBILITY_HIDDEN -DCOMPILER_RT_ARMHF_TARGET -c "$CRT/$s" -o "$W/crt-$(basename "$s").o"
done
"$LLVM/llvm-ar" rcs "$W/librt.a" "$W"/crt-*.o
lib() { # SONAME SOURCE
    "$CC" "${T[@]}" "${C[@]}" -fPIC -c "$HERE/$2" -o "$W/$1.o"
    $LLD -m armelf_linux_eabi -shared -soname "$1" --hash-style=both -z noexecstack -o "$H/lib/$1" "$W/$1.o" \
        "$SYSROOT/libdl.so.2" "$SYSROOT/libc.so.6"
}
exe() { # NAME SOURCE LIBS...
    local name=$1 src=$2; shift 2
    "$CC" "${T[@]}" "${C[@]}" -fno-pic -c "$HERE/$src" -o "$W/$name.o"
    $LLD -m armelf_linux_eabi --dynamic-linker=/lib/ld-linux-armhf.so.3 --export-dynamic --disable-new-dtags --hash-style=both --no-as-needed \
        -z noexecstack -rpath /h/lib -rpath /h/sony -rpath /h/syslib -o "$H/$name" "$CRTLIB/crt1.o" "$CRTLIB/crti.o" "$W/$name.o" "$@" \
        "$SYSROOT/libm.so.6" "$SYSROOT/libc.so.6" "$CRTLIB/libc_nonshared.a" "$SYSROOT/ld-linux-armhf.so.3" \
        "$W/librt.a" "$CRTLIB/crtn.o"
}
lib libasound.so asound-stub.c
lib libSoundServiceFw.so ssfw-stub.c
lib libpm_msc_stub.so msc-stub.c
exe SoundServiceFw-harness peq-harness.c "$H/lib/libasound.so" "$H/lib/libSoundServiceFw.so"
exe years-harness years-harness.c "$H/lib/libpm_msc_stub.so" "$SYSROOT/libMediaStoreServiceClient.so"
# r41: the DSEE shim's status-bar state (test-dsee-shim.sh); the device's libc++ for the shim's Bluetooth strings
exe dsee-harness dsee-harness.c "$H/lib/libSoundServiceFw.so" "$SYSROOT/libcxxrt.so.1" "$SYSROOT/libc++.so.1"
ls -la "$H" "$H/lib"
