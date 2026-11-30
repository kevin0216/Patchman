#!/usr/bin/env bash
# build-qjs.sh — QuickJS-ng's qjs for the NW-ZX300 (static musl), for netplayd's YouTube
# player-code solver (yt-dlp's ejs scripts). Same Docker image and musl toolchain as wifi-zx300.
#
#   ./build-qjs.sh          -> $ZX300_NETPLAY_WORK/out/qjs   (shipped as source/targets/nw-zx300/bin/qjs)
#   ./build-qjs.sh verify   first rebuild the ARMv5TE qjs of r19-r40 (c05f7a54...) byte for byte, then the above
#
# From QuickJS-ng 0.18.0 (github.com/quickjs-ng/quickjs v0.18.0 tarball, SHA-256 28bcd89a...; kept in
# $ZX300_NETPLAY_WORK/dl). r41: compiled for the ZX300's own CPU, the MT8590's Cortex-A7, by
# source/targets/nw-zx300/native/build-musl-tools.sh qjs, the one place its flags live:
#
#   arm-linux-musleabihf-gcc -B<musl-a7 sysroot>/lib/ -O2 -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard
#       -mthumb -ffp-contract=off -static -D_GNU_SOURCE -fno-ident -ffunction-sections -fdata-sections
#       -Wl,--gc-sections qjs.c gen/repl.c gen/standalone.c quickjs.c quickjs-libc.c libregexp.c
#       libunicode.c dtoa.c -lm -lpthread -latomic; strip
#
# linked against the Cortex-A7 musl libc of wifi-zx300/build-musl-a7.sh (run first; build-musl-tools.sh
# says so when it is missing). Before r41 this script ran the same command with the toolchain's ARMv5TE
# defaults and its stock libc (-O2, no CPU flags); "verify" reproduces that binary.
#
# Verify: the output's SHA-256 must equal bin/qjs (overlay.json new member 'qjs'); build-musl-tools.sh
# writes the attributes, ARM-state leftovers and link map under $MUSL_TOOLS_OUT/proof and maps, and
# source/tests/zx300-musl-tools/test-musl-tools.sh compares the old and new qjs under qemu (tests/*.js,
# netplayd's compile/solve recipe, math.js bit for bit).
#
#   ZX300_NETPLAY_WORK  work folder with dl/ and out/        (default /Volumes/Data/patchman-zx300-work/ytmusic)
#   MUSL_TOOLS_OUT      build-musl-tools.sh's output folder  (default $ZX300_NETPLAY_WORK/qjs-a7)
#   (and build-musl-tools.sh's own MUSL_A7_SYSROOT, MUSL_A7_VOLUME, MUSL_A7_TC_VOLUME)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${ZX300_NETPLAY_WORK:-/Volumes/Data/patchman-zx300-work/ytmusic}"
export ZX300_NETPLAY_WORK="$WORK" MUSL_TOOLS_OUT="${MUSL_TOOLS_OUT:-$WORK/qjs-a7}"
case "${1:-}" in ''|verify) ;; *) echo "usage: $0 [verify]" >&2; exit 2 ;; esac
mkdir -p "$WORK/out"
"$HERE/../source/targets/nw-zx300/native/build-musl-tools.sh" ${1:+"$1"} qjs
cp "$MUSL_TOOLS_OUT/qjs" "$WORK/out/qjs"
( cd "$WORK/out" && shasum -a 256 qjs | tee SHA256SUMS-qjs.txt )
