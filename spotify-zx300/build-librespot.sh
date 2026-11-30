#!/usr/bin/env bash
# build-librespot.sh — librespot 0.8.0 for the NW-ZX300 (ARMv7, Cortex-A7), one static binary.
#
#   ./build-librespot.sh      -> $ZX300_SPOTIFY_WORK/out/librespot
#
# Built on macOS (Apple silicon) with rustup's armv7-unknown-linux-musleabihf target and rust-lld;
# ring's C and assembly are compiled by Homebrew clang against the musl sysroot from musl.cc (the
# same tarball, same hash, as wifi-zx300/build.sh). Features: rustls with Mozilla's roots (no
# OpenSSL), the pure-Rust mDNS responder for Spotify Connect discovery, and no audio library: audio
# leaves through librespot's subprocess backend (see pcm-out.c).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${ZX300_SPOTIFY_WORK:-/Volumes/Data/patchman-zx300-work/spotify}"
MUSL_TGZ="${MUSL_TGZ:-/Volumes/Data/patchman-zx300-work/wifi/dl/musl/arm-linux-musleabihf-cross.tgz}"
MUSL_SHA=11e155a090789c854afb5d91e57c81f441ccdb92f7f277789c3a6d5884a68e58
LIBRESPOT_SHA=0e4922997e1c67d27b3f50dcc388ecb8a3c08eba23b764879071f6e9e8c07ec7
LLVM="${LLVM:-/opt/homebrew/opt/llvm/bin}"
T=armv7-unknown-linux-musleabihf
mkdir -p "$WORK/dl" "$WORK/src" "$WORK/out" "$WORK/cargo"
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

[ "$(sha "$MUSL_TGZ")" = "$MUSL_SHA" ] || { echo "musl toolchain hash mismatch: $MUSL_TGZ" >&2; exit 1; }
SYS="$WORK/musl-sysroot"
if [ ! -f "$SYS/lib/libc.a" ]; then
    mkdir -p "$SYS"
    tar xzf "$MUSL_TGZ" -C "$SYS" --strip-components=2 arm-linux-musleabihf-cross/arm-linux-musleabihf/include arm-linux-musleabihf-cross/arm-linux-musleabihf/lib
fi

L="$WORK/dl/librespot-0.8.0.tar.gz"
[ -f "$L" ] || curl -fsSL -o "$L" https://github.com/librespot-org/librespot/archive/refs/tags/v0.8.0.tar.gz
[ "$(sha "$L")" = "$LIBRESPOT_SHA" ] || { echo "librespot hash mismatch" >&2; exit 1; }
[ -d "$WORK/src/librespot-0.8.0" ] || tar xzf "$L" -C "$WORK/src"

rustup target list --installed | grep -qx "$T" || rustup target add "$T"
RUST_LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld | head -1)"

export CARGO_HOME="$WORK/cargo"
export CARGO_TARGET_DIR="$WORK/target"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_LINKER="$RUST_LLD"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_RUSTFLAGS="-C linker-flavor=ld.lld -C link-self-contained=yes -C target-feature=+crt-static -C target-cpu=cortex-a7 --remap-path-prefix=$WORK=/build --remap-path-prefix=$HOME=/home"
export CC_armv7_unknown_linux_musleabihf="$LLVM/clang"
export AR_armv7_unknown_linux_musleabihf="$LLVM/llvm-ar"
export CFLAGS_armv7_unknown_linux_musleabihf="--target=$T --sysroot=$SYS -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard"
export SOURCE_DATE_EPOCH=1735689600
cd "$WORK/src/librespot-0.8.0"
cargo build --release --locked --target "$T" --no-default-features --features "rustls-tls-webpki-roots,with-libmdns" \
    >"$WORK/librespot-build.log" 2>&1 || { tail -40 "$WORK/librespot-build.log"; exit 1; }
"$LLVM/llvm-strip" -o "$WORK/out/librespot" "$WORK/target/$T/release/librespot"
file "$WORK/out/librespot"
( cd "$WORK/out" && shasum -a 256 librespot | tee SHA256SUMS-librespot.txt )
