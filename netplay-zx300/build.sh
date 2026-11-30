#!/usr/bin/env bash
# netplayd build for the NW-ZX300 (static, Cortex-A7)

#########################
# Toolchain and sysroot #
#########################
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${ZX300_NETPLAY_WORK:-/Volumes/Data/patchman-zx300-work/ytmusic}"
MUSL_TGZ="${MUSL_TGZ:-/Volumes/Data/patchman-zx300-work/wifi/dl/musl/arm-linux-musleabihf-cross.tgz}"
MUSL_SHA=11e155a090789c854afb5d91e57c81f441ccdb92f7f277789c3a6d5884a68e58
LLVM="${LLVM:-/opt/homebrew/opt/llvm/bin}"
BUILD_STD="${BUILD_STD:-1}"
A7_LIBC="${A7_LIBC:-1}"
MUSL_A7_RUST="${MUSL_A7_RUST:-$HERE/../source/targets/nw-zx300/native/build-musl-a7-rust.sh}"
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
if [ "$BUILD_STD" = 1 ]; then
    rustup component list --installed | grep -q '^rust-src' || rustup component add rust-src
fi
# rust-lld of the building toolchain
SYSROOT="$(rustc --print sysroot)"
RUST_LLD="$SYSROOT/lib/rustlib/$(rustc -vV | sed -n 's/^host: //p')/bin/rust-lld"
RUSTC_COMMIT="$(rustc -vV | sed -n 's/^commit-hash: //p')"
SELF_CONTAINED="$SYSROOT/lib/rustlib/$T/lib/self-contained"
A7="-C target-cpu=cortex-a7 -C target-feature=+neon,+vfp4,+d32"
printf '#![no_std]\n#[inline(never)]\npub fn cortex_a7_build_attributes() {}\n' > "$WORK/a7-attributes.rs"
# shellcheck disable=SC2086
rustc --edition=2021 --target "$T" $A7 -C target-feature=+crt-static -C opt-level=3 -C panic=abort -C force-unwind-tables=no \
    --crate-type=lib --emit=obj -o "$WORK/a7-attributes.o" "$WORK/a7-attributes.rs" 2>/dev/null

# C runtime: A7 musl libc.a and crt files
SELF_CONTAINED_LINK=yes
LINK_C=""
if [ "$A7_LIBC" = 1 ]; then
    MUSL_A7="$("$MUSL_A7_RUST" "$(rustc -V | awk '{print $2}')" "$SELF_CONTAINED")"
    rm -rf "$WORK/rust-unwind"; mkdir -p "$WORK/rust-unwind"
    install -m 644 "$SELF_CONTAINED/libunwind.a" "$WORK/rust-unwind/libunwind.a"
    SELF_CONTAINED_LINK=no
    LINK_C="-Zpre-link-arg=$MUSL_A7/crt1.o -Zpre-link-arg=$MUSL_A7/crti.o -Zpre-link-arg=$SELF_CONTAINED/crtbegin.o -L native=$MUSL_A7 -L native=$WORK/rust-unwind -C link-arg=$SELF_CONTAINED/crtend.o -C link-arg=$MUSL_A7/crtn.o "
fi
LINKER="$RUST_LLD"
if [ "${LINK_MAPS:-0}" = 1 ]; then  # rust-lld plus -Map
    rm -rf "$WORK/maps"; mkdir -p "$WORK/maps"
    LINKER="$WORK/rust-lld-map"
    cat > "$LINKER" <<EOF
#!/bin/sh
out=; prev=
for a in "\$@"; do [ "\$prev" = -o ] && out="\$a"; prev="\$a"; done
name="\$(basename "\$out" | sed 's/-[0-9a-f]\\{16\\}\$//')"
printf '%s\\n' "\$@" > "$WORK/maps/\$name.args"
exec "$RUST_LLD" "\$@" -Map="$WORK/maps/\$name.map"
EOF
    chmod 755 "$LINKER"
    rm -f "$WORK/target/$T/release/netplayd" "$WORK/target/$T/release/deps/netplayd-"*   # so that it links (and maps) again
fi

#########
# Build #
#########
export CARGO_HOME="$WORK/cargo"
export CARGO_TARGET_DIR="$WORK/target"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_LINKER="$LINKER"
export CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_RUSTFLAGS="-C linker-flavor=ld.lld -C link-self-contained=$SELF_CONTAINED_LINK -C target-feature=+crt-static $A7 -Zpre-link-arg=$WORK/a7-attributes.o ${LINK_C}--remap-path-prefix=$WORK=/build --remap-path-prefix=$HOME=/home --remap-path-prefix=$HERE=/src --remap-path-prefix=$SYSROOT/lib/rustlib/src/rust=/rustc/$RUSTC_COMMIT"
export CC_armv7_unknown_linux_musleabihf="$LLVM/clang"
export AR_armv7_unknown_linux_musleabihf="$LLVM/llvm-ar"
export CFLAGS_armv7_unknown_linux_musleabihf="--target=$T --sysroot=$SYS -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard"
export SOURCE_DATE_EPOCH=1735689600
export RUSTC_BOOTSTRAP=1                     # -Z flags on the stable compiler
STD_ARGS=()
[ "$BUILD_STD" = 1 ] && STD_ARGS=(-Zbuild-std=std,panic_abort)   # panic = "abort" in Cargo.toml
cd "$HERE"
cargo build --release --locked --target "$T" ${STD_ARGS[@]+"${STD_ARGS[@]}"} >"$WORK/netplayd-build.log" 2>&1 || { tail -40 "$WORK/netplayd-build.log"; exit 1; }
"$LLVM/llvm-strip" -o "$WORK/out/netplayd" "$WORK/target/$T/release/netplayd"
if [ "${LINK_MAPS:-0}" = 1 ]; then cp "$WORK/maps/netplayd.map" "$WORK/maps/netplayd.args" "$WORK/out/"; fi
file "$WORK/out/netplayd"
echo "netplayd: $(wc -c < "$WORK/out/netplayd" | tr -d ' ') bytes (opt-level 3; v1 with opt-level \"s\" was 3322816)"
if [ "$A7_LIBC" = 1 ]; then echo "C runtime: A7 musl $MUSL_A7 (libunwind.a, crtbegin.o, crtend.o from rustup)"; else echo "C runtime: rustup's self-contained objects (A7_LIBC=0)"; fi
( cd "$WORK/out" && shasum -a 256 netplayd | tee SHA256SUMS-netplayd.txt )
