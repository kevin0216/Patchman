#!/usr/bin/env bash
# build-upstream-rust.sh — rebuild Patchman v1.5.1's two Rust payload members for the NW-ZX300's
# MediaTek MT8590 (2x Cortex-A7: ARMv7-A, Thumb-2, NEON, VFPv4 with FMA, hardware divide).
#
#   payload member  installed as                               sources (source/...)
#   profile         /system/vendor/sony-peq/sony-peq-profile   src/peq/profile-main.rs + hp_eq.rs
#   ui-helper       /system/vendor/sony-peq/sony-peq-ui        the same two + src/peq/ui-core.rs
#   (hp_eq.rs = third_party/cinder/player/cinder-ui/src/hp_eq.rs)
#
#   ./build-upstream-rust.sh   -> $OUT/profile, $OUT/ui-helper           stripped, ready to ship
#                                 $OUT/unstripped/{profile,ui-helper}    the same build before llvm-strip
#
# It is the same program as released: the same three files (checked against the hashes in
# SOURCE-MAP.json), put together the way tools/check-host.sh puts them together (crate "profile"; crate
# "ui" with the profile reader as a module), edition 2021, the released binaries' compiler (rustc
# 1.95.0, from their .comment), their target (armv7-unknown-linux-musleabihf: static, non-PIE, musl
# 1.2.5 and LLVM libunwind) and their panic strategy (unwind: a panic prints its message and exits
# 101). Only the code generation changes:
#   -C target-cpu=cortex-a7 -C target-feature=+neon,+vfp4,+d32
#        the armv7 target spec says +vfp3d16,-neon, so target-cpu alone would not use NEON or D16-D31.
#        Rust never fuses a*b+c into an FMA by itself, so the PEQ coefficients stay bit-identical.
#   opt-level 3, fat LTO, one codegen unit
#   -Zbuild-std=std,panic_unwind   core/alloc/std/compiler_builtins rebuilt from rust-src with the same
#        flags (RUSTC_BOOTSTRAP=1 on the pinned stable compiler), so the standard library is Cortex-A7
#        code as well and LTO can inline it into the program; rustup's prebuilt std is generic
#        ARMv7 + VFPv3-D16 and keeps that code even under LTO (per-function target attributes).
#        BUILD_STD=0 links rustup's prebuilt std instead.
#   the C runtime: musl's libc.a and crt1.o/crti.o/crtn.o come from build-musl-a7-rust.sh beside this
#        script, the musl rustc 1.95.0 ships in its self-contained objects (musl 1.2.5 with Rust's
#        CVE-2025-26519, CVE-2026-6042 and CVE-2026-40200 patches) built from musl's gpg-signed tarball
#        with Rust's own configure call but -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mthumb instead of rustup's
#        prebuilt generic copy (GCC 11.4, -march=armv7-a+fp: Thumb-2, VFPv3-D16, no NEON, no hardware
#        divide); musl's own -O2/-O3 levels kept, log/log2/pow without __FP_FAST_FMA so that libm gives
#        rustup's results bit for bit (except NaN results of fma/fmaf, which neither binary links).
#        A7_LIBC=0 links rustup's self-contained objects instead.
# Not rebuilt (kept from rustup's self-contained folder, generic ARMv7 Thumb-2 / VFPv3-D16 as in the
# released binaries): libunwind.a (LLVM libunwind: it unwinds a panic and prints backtraces) and
# crtbegin.o/crtend.o (compiler-rt's .init_array/.fini_array glue, a few dozen instructions).
# So the link runs with link-self-contained=no and names the runtime itself, in rustc's own order for
# a static non-PIE musl executable (rustc_target crt_objects: crt1.o crti.o crtbegin.o <program and
# libraries> crtend.o crtn.o); -lc resolves in the A7 folder, -lunwind in a folder that holds only
# rustup's libunwind.a. LINK_MAPS=1 writes the linker's maps to $OUT/maps/ (same binaries): every
# libc.a member there comes from the A7 folder.
#
# Build attributes: ld.lld keeps only the FIRST input's .ARM.attributes (it does not merge them, see
# the FIXME in lld/ELF/InputFiles.cpp), and the first input would be musl's crt1.o (rustup's says
# "7-A, VFPv3-D16"). The released binaries were linked by GNU ld, which merges. A one-function object
# compiled by the same rustc with the same codegen flags is therefore linked first; --gc-sections drops
# its never-called function, so it adds no code or data, and the attributes state what the code needs
# (cortex-a7, VFPv4, NEONv2+FMA, DIV) - the same tags as the post-LTO object of the program itself,
# plus Tag_ABI_optimization_goals (that object leaves it out because std mixes size- and
# speed-optimised functions).
#
# The shipped files are llvm-strip'ed copies of the unstripped build (cargo's strip=true would be a
# second build with a different -C metadata, so it would not be byte-for-byte the build checked here).
#
# Verify: the build is reproducible, so $OUT/profile and $OUT/ui-helper must equal the files the
# package ships (overlay.json members 'profile' and 'ui-helper'):
#   bin/upstream/sony-peq-profile  6c8b23b3cd649856f2b8bb778e8ad69cb5291d406079c4f754ab0b62eb15d79e
#   bin/upstream/sony-peq-ui       e42373ba09d8e93003518ea356c84392900ef4ca58352b381e2d1d5d9d067284
# (A7 musl 1.2.5 libc.a 77d029b0...); A7_LIBC=0 must give the r41 pair before this change (rustup's
# generic C runtime), 4edaacc2... / 7b2d7aa1... Behaviour, old vs new in ARM emulation:
#   source/tests/upstream-rust/equiv.sh OLD_DIR NEW_DIR RESULTS_DIR    (each DIR holds profile, ui-helper;
#   OLD_DIR = the v1.5.1 payload members, e.g. /Volumes/Data/patchman-zx300-work/bundle) -> "IDENTICAL".
#   (equiv.sh copies both pairs and makes them executable; it takes about 5-15 minutes under qemu.)
# UNIT_TESTS=1 also builds the upstream unit tests for the Cortex-A7 (run them under qemu).
# The boot guard pins the profile (patches/boot-guard.json, made by make-patches.py from
# bin/upstream/): after a rebuild run make-patches.py, then tools/pin-zx300.py.
#
# Environment overrides:
#   PATCHMAN_SOURCE   the repo's source/ folder (default: three folders up from this script)
#   ZX300_RUST_WORK   work folder (default /Volumes/Data/patchman-zx300-work/upstream-rust)
#   OUT               output folder (default $ZX300_RUST_WORK/out)
#   RUST_TOOLCHAIN    rustup toolchain (default 1.95.0; installed with rustup when missing)
#   BUILD_STD=0|1     rebuild std for the Cortex-A7 (default 1)
#   A7_LIBC=0|1       link the Cortex-A7 musl from build-musl-a7-rust.sh (default 1; 0 = rustup's own).
#                     1 needs what that script needs: Docker with the image patchman-zx300-wifi-build:1,
#                     gpg and gpgv, musl's signed release tarball (downloaded once), and a recipe there
#                     for this rustc (1.92.0 and 1.95.0 have one)
#   LINK_MAPS=1       also write the linker's maps and command lines to $OUT/maps/{profile,ui-helper}.{map,args}
#   LLVM              Homebrew LLVM bin folder with llvm-strip, -readelf, -objcopy, -objdump, -nm, -dwarfdump
#                     (default /opt/homebrew/opt/llvm/bin)
#   UNIT_TESTS=1      also build the upstream unit tests for the Cortex-A7 into $OUT/unit-tests
#   ALLOW_SOURCE_CHANGES=1   build even when the .rs files no longer match Patchman v1.5.1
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
# rustc 1.95.0: dist/channel-rust-1.95.0.toml has SHA-256
#   821ff14e4c4a1cbe1e8915f35aff0a3fbbdf8d293ad48ab8f31e3b0440c581f9
# and a good signature (channel-rust-1.95.0.toml.asc) from the Rust release key
#   108F 6620 5EAE B0AA A8DD 5E1C 85AB 96E6 FA1B E5FE;
# rustup checks every component it downloads against that manifest's SHA-256 list. With build-std,
# cargo fetches std's own crates.io dependencies, checked against rust-src's library/Cargo.lock.
RUSTC_COMMIT_1_95_0=59807616e1fa2540724bfbac14d7976d7e4a3860

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
die() { echo "build-upstream-rust: $*" >&2; exit 1; }
for tool in llvm-strip llvm-readelf llvm-objcopy llvm-objdump llvm-nm llvm-dwarfdump; do [ -x "$LLVM/$tool" ] || die "missing $LLVM/$tool"; done

PROFILE_RS="$SRC/src/peq/profile-main.rs"
UI_RS="$SRC/src/peq/ui-core.rs"
HPEQ_RS="$SRC/third_party/cinder/player/cinder-ui/src/hp_eq.rs"
check_source() { # FILE SHA256 (from SOURCE-MAP.json, Patchman v1.5.1)
    [ -f "$1" ] || die "missing $1"
    [ "$(sha "$1")" = "$2" ] && return 0
    [ "${ALLOW_SOURCE_CHANGES:-0}" = 1 ] && { echo "warning: $1 differs from Patchman v1.5.1" >&2; return 0; }
    die "$1 differs from the v1.5.1 source (set ALLOW_SOURCE_CHANGES=1 to build it anyway)"
}
check_source "$PROFILE_RS" be966354ac62e00c15fe05b500d3c543d646d0e5f8090d6a1ee7819215456c4c
check_source "$UI_RS"      5497e3ce8dcc8b2bc08baf81517634859b026d14289e1046d5b47936552af060
check_source "$HPEQ_RS"    45db881525dffc959c9ae5f04e8b860e112e980f222ae3f279995cfe2eadebdf

# --- toolchain ---------------------------------------------------------------------------------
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

# --- the C runtime (see the header) --------------------------------------------------------------------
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
if [ "${LINK_MAPS:-0}" = 1 ]; then   # rust-lld plus -Map (and the command line); the link itself is the same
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
          "$WORK/target/$T/release/deps/profile-"* "$WORK/target/$T/release/deps/ui-"*   # so that they link (and map) again
fi

# --- the two crates, exactly as tools/check-host.sh assembles them ----------------------------------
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

# --- build --------------------------------------------------------------------------------------
export CARGO_HOME="$WORK/cargo"            # std's crates.io dependencies (build-std) land here, not in ~/.cargo
export CARGO_TARGET_DIR="$WORK/target"
export RUSTC_BOOTSTRAP=1                   # -Z flags (build-std, pre-link-arg) on the pinned stable compiler
unset RUSTFLAGS CARGO_BUILD_RUSTFLAGS CARGO_TARGET_ARMV7_UNKNOWN_LINUX_MUSLEABIHF_RUSTFLAGS
CODEGEN=(-C target-cpu=cortex-a7 -C target-feature=+neon,+vfp4,+d32 -C target-feature=+crt-static)
ATTR="$WORK/a7-attributes.o"               # see "Build attributes" above
# One function, so that LLVM states the FP model of real code (an empty module gets other FP tags);
# no unwind info, so it references no personality routine and leaves symbol resolution (GOT order) as is.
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
    # No build machine paths in panic messages: std as /rustc/<commit> (as in rustup's std),
    # std's crates.io dependencies as /rust/deps, the Patchman sources as /patchman/source.
    "--remap-path-prefix=$HOME=/home"
    "--remap-path-prefix=$CARGO_HOME/registry/src=/rust/deps"
    "--remap-path-prefix=$WORK=/build"
    "--remap-path-prefix=$SRC=/patchman/source"
    "--remap-path-prefix=$SYSROOT/lib/rustlib/src/rust=/rustc/$COMMIT"
)
if [ "$BUILD_STD" = 1 ]; then              # fetch std's dependencies first so their folder can be remapped
    ( cd "$CRATES" && rustup run "$TC" cargo fetch --target "$T" "${STD_ARGS[@]}" >"$WORK/fetch.log" 2>&1 ) \
        || { tail -20 "$WORK/fetch.log"; die "cargo fetch failed"; }
fi
for d in "$CARGO_HOME"/registry/src/index.crates.io-*; do
    [ -d "$d" ] && flags+=("--remap-path-prefix=$d=/rust/deps")
done
CARGO_ENCODED_RUSTFLAGS="$(IFS=$'\x1f'; printf '%s' "${flags[*]}")"   # unit-separated: paths may hold spaces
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
    # The upstream unit tests (the ones tools/check-host.sh runs on the host), built with the same
    # flags for the Cortex-A7, to run in ARM emulation or on the player. hp_eq's fixture test reads
    # $CARGO_MANIFEST_DIR/../../cinder-home/tools/hpeq_fixture.txt = $WORK/cinder-home/tools/...;
    # the repo's copy has CRLF line ends, Cinder's (which the test compares with) has LF.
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

# --- what was built -----------------------------------------------------------------------------
for b in profile ui-helper; do
    echo "== $b: ARM build attributes"
    "$LLVM/llvm-readelf" -A "$OUT/unstripped/$b" | awk '/TagName:/{n=$2} /Value:/{v=$0; sub(/.*Value: /,"",v)}
        /Description:/{d=$0; sub(/.*Description: /,"",d)} /}/{if(n!=""){print "  Tag_" n ": " (d!=""?d:v)}; n=""; v=""; d=""}' \
        | grep -E 'CPU_name|CPU_arch:|THUMB_ISA|FP_arch|Advanced_SIMD|DIV_use|ABI_VFP_args'
    "$LLVM/llvm-readelf" -h -l "$OUT/$b" | grep -E '^ +Type:|INTERP' | sed 's/^ */  /'
    # llvm-strip changed nothing that is loaded.
    "$LLVM/llvm-objcopy" -O binary "$OUT/unstripped/$b" "$WORK/$b.unstripped.bin"
    "$LLVM/llvm-objcopy" -O binary "$OUT/$b" "$WORK/$b.bin"
    cmp -s "$WORK/$b.unstripped.bin" "$WORK/$b.bin" || die "$b: llvm-strip changed the loaded image"
    ! "$LLVM/llvm-nm" "$OUT/unstripped/$b" | grep -q cortex_a7_build_attributes || die "$b: attributes function was linked in"
    # The C runtime's compile units (musl and libunwind keep their DWARF): which CPU they were built for.
    "$LLVM/llvm-dwarfdump" --debug-info "$OUT/unstripped/$b" 2>/dev/null | sed -n 's/.*DW_AT_producer.*("\(GNU [^"]*\)").*/\1/p' \
        | awk '/cortex-a7/{a7++; next} /armv7-a/{gen++; next} {other++} END{printf "  C runtime compile units: %d cortex-a7, %d generic armv7-a, %d assembler/other\n", a7, gen, other}'
    # Instructions only a VFPv4/NEON/IDIV core has (counted in the unstripped copy, whose mapping
    # symbols tell ARM code from the Thumb code of musl).
    "$LLVM/llvm-objdump" -d --no-show-raw-insn --triple=armv7a-linux-gnueabihf --mattr=+neon,+vfp4,+d32,+hwdiv-arm,+hwdiv "$OUT/unstripped/$b" \
        | awk '{m=$2} m~/^vfm[as]|^vfnm[as]/{fma++} m~/^v(ld|st)[1-4]\./{ldst++} m~/^[us]div/{div++}
               END{printf "  fused multiply-add %d, NEON loads/stores %d, hardware divides %d\n", fma, ldst, div}'
done
( cd "$OUT" && for b in profile ui-helper; do printf '%s  %s (%s bytes)\n' "$(sha "$b")" "$b" "$(wc -c < "$b" | tr -d ' ')"; done | tee SHA256SUMS-upstream-rust.txt )
echo "rustc $COMMIT, build-std=$BUILD_STD, C runtime: $([ "$A7_LIBC" = 1 ] && echo "A7 musl $MUSL_A7 (libunwind.a, crtbegin.o, crtend.o from rustup)" || echo "rustup's self-contained objects")."
echo "To ship: copy profile and ui-helper to targets/nw-zx300/bin/upstream/sony-peq-profile and sony-peq-ui, then"
echo "run targets/nw-zx300/make-patches.py (the boot guard pins the profile) and tools/pin-zx300.py."
