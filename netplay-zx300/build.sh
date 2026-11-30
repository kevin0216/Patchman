#!/usr/bin/env bash
# build.sh — netplayd for the NW-ZX300 (ARMv7, Cortex-A7), one static binary.
#
#   ./build.sh            -> $ZX300_NETPLAY_WORK/out/netplayd
#
# Built on macOS (Apple silicon) with rustup's armv7-unknown-linux-musleabihf target and rust-lld;
# ring's C and assembly are compiled by Homebrew clang against the musl sysroot from musl.cc (the
# same tarball, same hash, as wifi-zx300/build.sh and spotify-zx300/build-librespot.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${ZX300_NETPLAY_WORK:-/Volumes/Data/patchman-zx300-work/ytmusic}"
MUSL_TGZ="${MUSL_TGZ:-/Volumes/Data/patchman-zx300-work/wifi/dl/musl/arm-linux-musleabihf-cross.tgz}"
MUSL_SHA=11e155a090789c854afb5d91e57c81f441ccdb92f7f277789c3a6d5884a68e58
LLVM="${LLVM:-/opt/homebrew/opt/llvm/bin}"
T=armv7-unknown-linux-musleabihf
mkdir -p "$WORK/out" "$WORK/cargo"
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

[ "$(sha "$MUSL_TGZ")" = "$MUSL_SHA" ] || { echo "musl toolchain hash mismatch: $MUSL_TGZ" >&2; exit 1; }
SYS="$WORK/musl-sysroot"
if [ ! -f "$SYS/lib/libc.a" ]; then
    mkdir -p "$SYS"
    tar xzf "$MUSL_TGZ" -C "$SYS" --strip-components=2 arm-linux-musleabihf-cross/arm-linux-musleabihf/include arm-linux-musleabihf-cross/arm-linux-musleabihf/lib
fi

rustup target list --installed | grep -qx "$T" || rustup target add "$T"
RUST_LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld | head -1)"

export CARGO_HOME="$WORK/cargo"
export CARGO_TARGET_DIR="$WORK/target"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_LINKER="$RUST_LLD"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_RUSTFLAGS="-C linker-flavor=ld.lld -C link-self-contained=yes -C target-feature=+crt-static -C target-cpu=cortex-a7 --remap-path-prefix=$WORK=/build --remap-path-prefix=$HOME=/home --remap-path-prefix=$HERE=/src"
export CC_armv7_unknown_linux_musleabihf="$LLVM/clang"
export AR_armv7_unknown_linux_musleabihf="$LLVM/llvm-ar"
export CFLAGS_armv7_unknown_linux_musleabihf="--target=$T --sysroot=$SYS -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard"
export SOURCE_DATE_EPOCH=1735689600
cd "$HERE"
cargo build --release --locked --target "$T" >"$WORK/netplayd-build.log" 2>&1 || { tail -40 "$WORK/netplayd-build.log"; exit 1; }
"$LLVM/llvm-strip" -o "$WORK/out/netplayd" "$WORK/target/$T/release/netplayd"
file "$WORK/out/netplayd"
( cd "$WORK/out" && shasum -a 256 netplayd | tee SHA256SUMS-netplayd.txt )
