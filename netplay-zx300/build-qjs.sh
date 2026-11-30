#!/usr/bin/env bash
# build-qjs.sh — QuickJS-ng's qjs for the NW-ZX300 (static, ARMv7 musl), for netplayd's YouTube
# player-code solver (yt-dlp's ejs scripts). Same Docker image and musl toolchain as wifi-zx300.
#
#   ./build-qjs.sh        -> $ZX300_NETPLAY_WORK/out/qjs
set -euo pipefail
WORK="${ZX300_NETPLAY_WORK:-/Volumes/Data/patchman-zx300-work/ytmusic}"
TGZ="$WORK/dl/quickjs-ng-0.18.0.tar.gz"
SHA=28bcd89aa3683fd2a946537e5ce3f11cc46b5cbf3383c7561aaef3df5ff9f1dd
[ -f "$TGZ" ] || curl -fsSL -o "$TGZ" https://github.com/quickjs-ng/quickjs/archive/refs/tags/v0.18.0.tar.gz
[ "$(shasum -a 256 "$TGZ" | cut -d' ' -f1)" = "$SHA" ] || { echo "quickjs-ng tarball hash mismatch" >&2; exit 1; }
mkdir -p "$WORK/out" "$WORK/qjs-src"
tar xzf "$TGZ" -C "$WORK/qjs-src"
docker run --rm --platform linux/amd64 -v "$WORK/qjs-src/quickjs-0.18.0":/q -v "$WORK/out":/o -v patchman-zx300-wifi-work:/work \
    patchman-zx300-wifi-build:1 bash -c '
set -e
export PATH=/work/userland/arm-linux-musleabihf-cross/bin:$PATH
cd /q
arm-linux-musleabihf-gcc -static -O2 -D_GNU_SOURCE -fno-ident -ffunction-sections -fdata-sections -Wl,--gc-sections \
    -o /o/qjs qjs.c gen/repl.c gen/standalone.c quickjs.c quickjs-libc.c libregexp.c libunicode.c dtoa.c -lm -lpthread -latomic
arm-linux-musleabihf-strip /o/qjs'
file "$WORK/out/qjs"
( cd "$WORK/out" && shasum -a 256 qjs | tee SHA256SUMS-qjs.txt )
