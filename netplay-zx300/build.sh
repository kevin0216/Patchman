#!/usr/bin/env bash
# build.sh — netplayd for the NW-ZX300 (ARMv7, Cortex-A7), one static binary.
#
#   ./build.sh            -> $ZX300_NETPLAY_WORK/out/netplayd
#
# Built on macOS (Apple silicon) with rustup's armv7-unknown-linux-musleabihf target and rust-lld;
# ring's C and assembly are compiled by Homebrew clang against the musl sysroot from musl.cc (the
# same tarball, same hash, as wifi-zx300/build.sh and spotify-zx300/build-librespot.sh).
#
# Code generation is for the MT8590's Cortex-A7: target-cpu=cortex-a7 plus +neon,+vfp4,+d32 (the
# armv7 target spec turns NEON and D16-D31 off, so target-cpu alone would not use them; Rust never
# fuses a*b+c into an FMA by itself, so decoded and resampled samples stay bit-identical), and std is
# rebuilt from rust-src with the same flags (-Zbuild-std, RUSTC_BOOTSTRAP=1 on the stable compiler),
# so the standard library is Cortex-A7 code too instead of rustup's generic ARMv7 + VFPv3-D16 std.
# BUILD_STD=0 links rustup's prebuilt std instead.
# The C runtime is Cortex-A7 code too, except two small pieces. musl's libc.a and crt1.o/crti.o/crtn.o
# come from source/targets/nw-zx300/native/build-musl-a7-rust.sh: the musl release this rustc ships in
# its self-contained objects (rustc 1.92.0: musl 1.2.3 with Rust's two CVE-2025-26519 iconv patches),
# from musl's gpg-signed tarball, built with Rust's own configure call but -mcpu=cortex-a7
# -mfpu=neon-vfpv4 -mthumb (musl's own -Os/-O3 levels kept; log/log2/pow without __FP_FAST_FMA, so
# libm gives rustup's results bit for bit, except NaN results of fma/fmaf, which netplayd does not link)
# instead of rustup's generic ARMv7 / VFPv3-D16 build. Kept
# from rustup's self-contained folder: libunwind.a (LLVM libunwind, only reached when std prints a
# backtrace) and crtbegin.o/crtend.o (compiler-rt's .init_array/.fini_array glue, a few dozen
# instructions): generic ARMv7 Thumb-2 / VFPv3-D16 still. The link therefore runs with
# link-self-contained=no and names the runtime itself, in rustc's own order for a static non-PIE musl
# executable (rustc_target crt_objects: crt1.o crti.o crtbegin.o <program and libraries> crtend.o
# crtn.o; -lc from the A7 folder, -lunwind from a folder holding only rustup's libunwind.a).
# A7_LIBC=0 links rustup's self-contained runtime instead (link-self-contained=yes: the r41 netplayd
# 1cd8e3b5... before this change, rebuilt byte for byte). LINK_MAPS=1 also writes the linker's map
# and command line ($WORK/out/netplayd.map, netplayd.args; the binary is the same): the map shows
# where every libc.a member came from.
# Needs for A7_LIBC=1, through build-musl-a7-rust.sh: Docker with the image patchman-zx300-wifi-build:1
# (made by wifi-zx300/build.sh), gpg and gpgv, and musl's signed release tarball (downloaded once from
# musl.libc.org into /Volumes/Data/patchman-zx300-work/dl/musl-releases; the A7 libc is cached in
# /Volumes/Data/patchman-zx300-work/musl-a7-rust). That script has recipes only for rustc 1.92.0 and
# 1.95.0, and this build uses the default (stable) rustc: with any other release it stops with
# "no recipe for Rust X" until a recipe is added there. A7_LIBC=0 needs none of this.
# ld.lld keeps only the first input's .ARM.attributes (it would be crt1.o's), so a one-function object
# made by the same rustc with the same codegen flags is linked first: --gc-sections drops the
# function, and the attributes say cortex-a7, VFPv4, NEONv2+FMA, DIV (as in
# source/targets/nw-zx300/native/build-upstream-rust.sh).
# RUSTC_BOOTSTRAP=1 (for the -Z flags) also lets proc-macro2's build script use proc_macro's span
# API at compile time; nothing of that reaches the binary.
#
# Verify: the build is reproducible. With rustc 1.92.0 (ded5c06cf) $WORK/out/netplayd must be the
# shipped source/targets/nw-zx300/bin/netplayd, 5ddfce147053dee1f9ce309b30dc507b92af7939d9714fb01569ee2c1726e6dc
# (r50, 2026-12-06: Look up lyrics and the lyrics mark for Sony's songs, src/sonylrc.rs, mtpdb.rs, serve.rs,
# yt.rs; two builds byte for byte the same; before it, dfa45abe... r49, 2026-12-05: the level meter rests
# with the screen off, src/output.rs, spectrum.rs, serve.rs; before that, 5dd28741... r47;
# r44, 2026-12-02: fewer wake-ups, src/net.rs, dlna.rs, cache.rs; two builds byte for byte the same;
# before it, 68f787d1... r43, 2026-12-01: network changes, src/net.rs; before that,
# 01a81a3e...: A7 musl 1.2.3 libc.a 3612956e...; 2026-12-01: without r27's USB wake lock, which moved into Sony's
# USB daemon; r42's 6ebb910c... was rebuilt byte for byte from its source first). The relink itself
# was checked on the program before those fixes: A7 build 52336fe1..., while A7_LIBC=0 gave 1cd8e3b5...
# (the same program on rustup's generic C runtime). Behaviour, old vs new under
# qemu-arm -cpu cortex-a7: usage, unknown command and url-decode of seven formats with HTTP seeks give
# byte-identical stdout/stderr/WAV (Patchman's netplay smoke test), and `cargo test --offline --locked`
# passes on the host.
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
# rust-lld of the toolchain that builds (a glob over ~/.rustup/toolchains picks whichever sorts first).
SYSROOT="$(rustc --print sysroot)"
RUST_LLD="$SYSROOT/lib/rustlib/$(rustc -vV | sed -n 's/^host: //p')/bin/rust-lld"
RUSTC_COMMIT="$(rustc -vV | sed -n 's/^commit-hash: //p')"
SELF_CONTAINED="$SYSROOT/lib/rustlib/$T/lib/self-contained"
A7="-C target-cpu=cortex-a7 -C target-feature=+neon,+vfp4,+d32"
printf '#![no_std]\n#[inline(never)]\npub fn cortex_a7_build_attributes() {}\n' > "$WORK/a7-attributes.rs"
# shellcheck disable=SC2086
rustc --edition=2021 --target "$T" $A7 -C target-feature=+crt-static -C opt-level=3 -C panic=abort -C force-unwind-tables=no \
    --crate-type=lib --emit=obj -o "$WORK/a7-attributes.o" "$WORK/a7-attributes.rs" 2>/dev/null

# The C runtime (header): A7 musl libc.a + crt1.o/crti.o/crtn.o, rustup's crtbegin.o/crtend.o/libunwind.a.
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
if [ "${LINK_MAPS:-0}" = 1 ]; then   # rust-lld plus -Map (and the command line); the link itself is the same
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
