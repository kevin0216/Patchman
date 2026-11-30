#!/usr/bin/env bash
# Rebuild the two upstream Rust payload binaries for the Cortex-A7
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "${PATCHMAN_SOURCE:-$HERE/../../..}" && pwd)"
WORK="${ZX300_RUST_WORK:-/Volumes/Data/patchman-zx300-work/upstream-rust}"
OUT="${OUT:-$WORK/out}"
TC="${RUST_TOOLCHAIN:-1.95.0}"
BUILD_STD="${BUILD_STD:-1}"
A7_LIBC="${A7_LIBC:-1}"
LLVM="${LLVM:-/opt/homebrew/opt/llvm/bin}"
T=armv7-unknown-linux-musleabihf
# rustc 1.95.0 commit (from its signed manifest)
RUSTC_COMMIT_1_95_0=59807616e1fa2540724bfbac14d7976d7e4a3860

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
die() { echo "build-upstream-rust: $*" >&2; exit 1; }
for tool in llvm-strip llvm-readelf llvm-objcopy llvm-objdump llvm-nm llvm-dwarfdump; do [ -x "$LLVM/$tool" ] || die "missing $LLVM/$tool"; done

PROFILE_RS="$SRC/src/peq/profile-main.rs"
UI_RS="$SRC/src/peq/ui-core.rs"
HPEQ_RS="$SRC/third_party/cinder/player/cinder-ui/src/hp_eq.rs"
check_source() { # FILE SHA256 (from SOURCE-MAP.json)
    [ -f "$1" ] || die "missing $1"
    [ "$(sha "$1")" = "$2" ] && return 0
    [ "${ALLOW_SOURCE_CHANGES:-0}" = 1 ] && { echo "warning: $1 differs from Patchman v1.5.1" >&2; return 0; }
    die "$1 differs from the v1.5.1 source (set ALLOW_SOURCE_CHANGES=1 to build it anyway)"
}
check_source "$PROFILE_RS" be966354ac62e00c15fe05b500d3c543d646d0e5f8090d6a1ee7819215456c4c
check_source "$UI_RS"      5497e3ce8dcc8b2bc08baf81517634859b026d14289e1046d5b47936552af060
check_source "$HPEQ_RS"    45db881525dffc959c9ae5f04e8b860e112e980f222ae3f279995cfe2eadebdf

# ================================================================================================= #
#   Toolchain
command -v rustup >/dev/null || die "rustup not found"
if ! rustup run "$TC" rustc -V >/dev/null 2>&1; then
    rustup toolchain install "$TC" --profile minimal --target "$T" --component rust-src --no-self-update
fi
rustup target list --toolchain "$TC" --installed | grep -qx "$T" || rustup target add --toolchain "$TC" "$T"
if [ "$BUILD_STD" = 1 ] && ! rustup component list --toolchain "$TC" --installed | grep -q '^rust-src'; then
    rustup component add --toolchain "$TC" rust-src
fi
RUSTC_VV="$(rustup run "$TC" rustc -vV)"
COMMIT="$(printf '%s\n' "$RUSTC_VV" | sed -n 's/^commit-hash: //p')"
HOST="$(printf '%s\n' "$RUSTC_VV" | sed -n 's/^host: //p')"
if [ "$TC" = 1.95.0 ] && [ "$COMMIT" != "$RUSTC_COMMIT_1_95_0" ]; then die "toolchain 1.95.0 has commit $COMMIT"; fi
SYSROOT="$(rustup run "$TC" rustc --print sysroot)"
RUST_LLD="$SYSROOT/lib/rustlib/$HOST/bin/rust-lld"
[ -x "$RUST_LLD" ] || die "missing $RUST_LLD"
SELF_CONTAINED="$SYSROOT/lib/rustlib/$T/lib/self-contained"
RELEASE="$(printf '%s\n' "$RUSTC_VV" | sed -n 's/^release: //p')"

# ================================================================================================= #
#   C runtime
SELF_CONTAINED_LINK=yes
LINK_C=()
if [ "$A7_LIBC" = 1 ]; then
    MUSL_A7="$("$HERE/build-musl-a7-rust.sh" "$RELEASE" "$SELF_CONTAINED")" || die "build-musl-a7-rust.sh failed"
    rm -rf "$WORK/rust-unwind"; mkdir -p "$WORK/rust-unwind"
    install -m 644 "$SELF_CONTAINED/libunwind.a" "$WORK/rust-unwind/libunwind.a"
    SELF_CONTAINED_LINK=no
    LINK_C=("-Zpre-link-arg=$MUSL_A7/crt1.o" "-Zpre-link-arg=$MUSL_A7/crti.o" "-Zpre-link-arg=$SELF_CONTAINED/crtbegin.o"
            -L "native=$MUSL_A7" -L "native=$WORK/rust-unwind"
            -C "link-arg=$SELF_CONTAINED/crtend.o" -C "link-arg=$MUSL_A7/crtn.o")
fi
LINKER="$RUST_LLD"
if [ "${LINK_MAPS:-0}" = 1 ]; then   # rust-lld plus -Map (same link)
    rm -rf "$WORK/maps"; mkdir -p "$WORK/maps" "$OUT/maps"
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
    rm -f "$WORK/target/$T/release/profile" "$WORK/target/$T/release/ui" \
           "$WORK/target/$T/release/deps/profile-"* "$WORK/target/$T/release/deps/ui-"*   # force a relink
fi

# ================================================================================================= #
#   Crates (assembled like tools/check-host.sh)
CRATES="$WORK/crates"
mkdir -p "$CRATES/profile/src" "$CRATES/ui/src" "$OUT/unstripped"
cat > "$CRATES/Cargo.toml" <<'EOF'
[workspace]
members = ["profile", "ui"]
resolver = "2"

[profile.release]
opt-level = 3
lto = true
codegen-units = 1
panic = "unwind"   # as released: a panic prints its message and exits 101
debug = false
incremental = false
strip = false      # build-upstream-rust.sh ships llvm-strip'ed copies of exactly this build
EOF
for crate in profile ui; do
    cat > "$CRATES/$crate/Cargo.toml" <<EOF
[package]
name = "$crate"
version = "1.5.1"
edition = "2021"
publish = false

[[bin]]
name = "$crate"
path = "src/main.rs"
EOF
done
COMMON="#[allow(dead_code)]
#[path = r#\"$HPEQ_RS\"#]
mod hp_eq;"
printf '%s\ninclude!(r#"%s"#);\n' "$COMMON" "$PROFILE_RS" > "$CRATES/profile/src/main.rs"
printf '%s\n#[allow(dead_code)]\nmod profile { use crate::hp_eq;\ninclude!(r#"%s"#);\ninclude!(r#"%s"#);\n}\nfn main(){profile::ui_main();}\n' \
    "$COMMON" "$PROFILE_RS" "$UI_RS" > "$CRATES/ui/src/main.rs"

# ================================================================================================= #
#   Build
export CARGO_HOME="$WORK/cargo"            # build-std's crates.io deps
export CARGO_TARGET_DIR="$WORK/target"
export RUSTC_BOOTSTRAP=1                   # -Z flags on stable
unset RUSTFLAGS CARGO_BUILD_RUSTFLAGS CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_RUSTFLAGS
CODEGEN=(-C target-cpu=cortex-a7 -C target-feature=+neon,+vfp4,+d32 -C target-feature=+crt-static)
ATTR="$WORK/a7-attributes.o"               # linked first for .ARM.attributes
# One real function (empty module gets other FP tags), no unwind info
printf '#![no_std]\n#[inline(never)]\npub fn cortex_a7_build_attributes() {}\n' > "$WORK/a7-attributes.rs"
rustup run "$TC" rustc --edition=2021 --target "$T" "${CODEGEN[@]}" -C opt-level=3 -C panic=abort \
    -C force-unwind-tables=no --crate-type=lib --emit=obj -o "$ATTR" "$WORK/a7-attributes.rs" 2>/dev/null
STD_ARGS=()
[ "$BUILD_STD" = 1 ] && STD_ARGS=(-Zbuild-std=std,panic_unwind)
flags=(
    "${CODEGEN[@]}"
    -C "linker=$LINKER" -C linker-flavor=ld.lld -C "link-self-contained=$SELF_CONTAINED_LINK"
    "-Zpre-link-arg=$ATTR"
    ${LINK_C[@]+"${LINK_C[@]}"}
    # No build machine paths in panic messages
    "--remap-path-prefix=$HOME=/home"
    "--remap-path-prefix=$CARGO_HOME/registry/src=/rust/deps"
    "--remap-path-prefix=$WORK=/build"
    "--remap-path-prefix=$SRC=/patchman/source"
    "--remap-path-prefix=$SYSROOT/lib/rustlib/src/rust=/rustc/$COMMIT"
)
if [ "$BUILD_STD" = 1 ]; then              # fetch std's deps first (path remap)
    ( cd "$CRATES" && rustup run "$TC" cargo fetch --target "$T" "${STD_ARGS[@]}" >"$WORK/fetch.log" 2>&1 ) \
        || { tail -20 "$WORK/fetch.log"; die "cargo fetch failed"; }
fi
for d in "$CARGO_HOME"/registry/src/index.crates.io-*; do
    [ -d "$d" ] && flags+=("--remap-path-prefix=$d=/rust/deps")
done
CARGO_ENCODED_RUSTFLAGS="$(IFS=$'\x1f'; printf '%s' "${flags[*]}")"   # unit-separated
export CARGO_ENCODED_RUSTFLAGS
export SOURCE_DATE_EPOCH=1735689600
cd "$CRATES"
rustup run "$TC" cargo build --release --target "$T" ${STD_ARGS[@]+"${STD_ARGS[@]}"} \
    >"$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log"; die "cargo build failed"; }
for pair in profile:profile ui:ui-helper; do
    crate="${pair%%:*}" b="${pair#*:}"
    install -m 755 "$CARGO_TARGET_DIR/$T/release/$crate" "$OUT/unstripped/$b"
    "$LLVM/llvm-strip" --strip-all -o "$OUT/$b" "$OUT/unstripped/$b"
    chmod 755 "$OUT/$b"
    if [ "${LINK_MAPS:-0}" = 1 ]; then cp "$WORK/maps/$crate.map" "$OUT/maps/$b.map"; cp "$WORK/maps/$crate.args" "$OUT/maps/$b.args"; fi
done

if [ "${UNIT_TESTS:-0}" = 1 ]; then
    # Upstream unit tests (fixture needs an LF copy)
    mkdir -p "$WORK/cinder-home/tools" "$OUT/unit-tests"
    tr -d '\r' < "$SRC/third_party/cinder/cinder-home/tools/hpeq_fixture.txt" > "$WORK/cinder-home/tools/hpeq_fixture.txt"
    rustup run "$TC" cargo test --profile release --no-run --target "$T" ${STD_ARGS[@]+"${STD_ARGS[@]}"} \
        --message-format=json-render-diagnostics >"$WORK/unit-tests.json" 2>"$WORK/unit-tests.log" \
        || { tail -40 "$WORK/unit-tests.log"; die "cargo test --no-run failed"; }
    for crate in profile ui; do
        exe="$(grep '"profile":{"opt_level"' "$WORK/unit-tests.json" | grep "\"name\":\"$crate\"" | grep '"test":true' \
            | sed -n 's/.*"executable":"\([^"]*\)".*/\1/p' | head -1)"
        [ -n "$exe" ] || die "no unit-test executable for $crate"
        install -m 755 "$exe" "$OUT/unit-tests/$crate-tests"
    done
    echo "unit tests: $OUT/unit-tests (they read $WORK/cinder-home/tools/hpeq_fixture.txt)"
fi

# ================================================================================================= #
#   Build report
for b in profile ui-helper; do
    echo "== $b: ARM build attributes"
    "$LLVM/llvm-readelf" -A "$OUT/unstripped/$b" | awk '/TagName:/{n=$2} /Value:/{v=$0; sub(/.*Value: /,"",v)}
        /Description:/{d=$0; sub(/.*Description: /,"",d)} /}/{if(n!=""){print "  Tag_" n ": " (d!=""?d:v)}; n=""; v=""; d=""}' \
        | grep -E 'CPU_name|CPU_arch:|THUMB_ISA|FP_arch|Advanced_SIMD|DIV_use|ABI_VFP_args'
    "$LLVM/llvm-readelf" -h -l "$OUT/$b" | grep -E '^ +Type:|INTERP' | sed 's/^ */  /'
    # llvm-strip must not change the loaded image
    "$LLVM/llvm-objcopy" -O binary "$OUT/unstripped/$b" "$WORK/$b.unstripped.bin"
    "$LLVM/llvm-objcopy" -O binary "$OUT/$b" "$WORK/$b.bin"
    cmp -s "$WORK/$b.unstripped.bin" "$WORK/$b.bin" || die "$b: llvm-strip changed the loaded image"
    ! "$LLVM/llvm-nm" "$OUT/unstripped/$b" | grep -q cortex_a7_build_attributes || die "$b: attributes function was linked in"
    # CPU of the C runtime's compile units (from DWARF)
    "$LLVM/llvm-dwarfdump" --debug-info "$OUT/unstripped/$b" 2>/dev/null | sed -n 's/.*DW_AT_producer.*("\(GNU [^"]*\)").*/\1/p' \
        | awk '/cortex-a7/{a7++; next} /armv7-a/{gen++; next} {other++} END{printf "  C runtime compile units: %d cortex-a7, %d generic armv7-a, %d assembler/other\n", a7, gen, other}'
    # VFPv4/NEON/IDIV-only instructions
    "$LLVM/llvm-objdump" -d --no-show-raw-insn --triple=armv7a-linux-gnueabihf --mattr=+neon,+vfp4,+d32,+hwdiv-arm,+hwdiv "$OUT/unstripped/$b" \
        | awk '{m=$2} m~/^vfm[as]|^vfnm[as]/{fma++} m~/^v(ld|st)[1-4]\./{ldst++} m~/^[us]div/{div++}
               END{printf "  fused multiply-add %d, NEON loads/stores %d, hardware divides %d\n", fma, ldst, div}'
done
( cd "$OUT" && for b in profile ui-helper; do printf '%s  %s (%s bytes)\n' "$(sha "$b")" "$b" "$(wc -c < "$b" | tr -d ' ')"; done | tee SHA256SUMS-upstream-rust.txt )
echo "rustc $COMMIT, build-std=$BUILD_STD, C runtime: $([ "$A7_LIBC" = 1 ] && echo "A7 musl $MUSL_A7 (libunwind.a, crtbegin.o, crtend.o from rustup)" || echo "rustup's self-contained objects")."
echo "To ship: copy profile and ui-helper to targets/nw-zx300/bin/upstream/sony-peq-profile and sony-peq-ui, then"
echo "run targets/nw-zx300/make-patches.py (the boot guard pins the profile) and tools/pin-zx300.py."
