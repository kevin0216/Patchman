#!/usr/bin/env bash
# Rebuild rustup's armv7 musl libc for the Cortex-A7 (Rust binaries)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
RV="${1:-}"
SC="${2:-}"
[ -n "$RV" ] || { echo "usage: $0 RUST_VERSION [SELF_CONTAINED_DIR]" >&2; exit 2; }
ROOT="${ZX300_MUSL_A7_RUST_WORK:-/Volumes/Data/patchman-zx300-work/musl-a7-rust}"
DL="${MUSL_RELEASES_DL:-/Volumes/Data/patchman-zx300-work/dl/musl-releases}"
TGZ="${MUSL_TGZ:-/Volumes/Data/patchman-zx300-work/wifi/dl/musl/arm-linux-musleabihf-cross.tgz}"
PATCHDIR="$HERE/musl-rust-patches"
IMAGE=patchman-zx300-wifi-build:1     # made by wifi-zx300/build.sh
die() { echo "build-musl-a7-rust: $*" >&2; exit 1; }
log() { echo "$*" >&2; }

MUSL_KEY_URL=https://musl.libc.org/musl.pub
MUSL_KEY_SHA256=bf6baaa63c2c4958636850a24bb9d2d514c8b6a1b3ab9c08f3b75910fb6f57be
MUSL_KEY_FPR=836489290BB6B70F99FFDA0556BCDB593020450F      # musl libc <musl@libc.org>
TC_URL=https://musl.cc/arm-linux-musleabihf-cross.tgz
TC_SHA256=11e155a090789c854afb5d91e57c81f441ccdb92f7f277789c3a6d5884a68e58   # as in wifi-zx300/build.sh
A7_CFLAGS="-fPIC -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb"
FMA_OFF="src/math/log src/math/log_data src/math/log2 src/math/log2_data src/math/pow"

patch_sha() {
    case "$1" in
        cve-2025-26519-1.diff)    echo 9594d9ecba0a67415d0efa5e98a584a44e9b87121ce198b89eac1a6f016ecced ;;
        cve-2025-26519-2.diff)    echo adfc006b789382f5c7f756296f97353810671b6426983ccbcbec2c80d01beff8 ;;
        musl-cve-2026-6042.diff)  echo 444fa70e52ca158fb7d4bad560637790bbf8f72e80b82fff840dd66fa83091e3 ;;
        musl-cve-2026-40200.diff) echo 1ee29f64f9ca8e8ad7c349779d661ff6b52126a27575d3586981357a52c406fb ;;
        *) die "unknown patch $1" ;;
    esac
}
case "$RV" in
    1.92.0) MV=1.2.3
            MUSL_SHA256=7d5b0b6062521e4627e099e4c9dc8248d32a30285e959b7eecaa780cf8cfd4a4
            MUSL_ASC_SHA256=eb83fe63629f569ca1bd2b52b852093c75656bc526ff19c1402151d7cd584ba2
            PATCHES="cve-2025-26519-1.diff cve-2025-26519-2.diff" ;;
    1.95.0) MV=1.2.5
            MUSL_SHA256=a9a118bbe84d8764da0ea0d28b3ab3fae8477fc7e4085d90102b8596fc7c75e4
            MUSL_ASC_SHA256=d9030116fd03e4acfa0b665a13a5de46110296b4e30bb8e67be1f08af29f6306
            PATCHES="cve-2025-26519-1.diff cve-2025-26519-2.diff musl-cve-2026-6042.diff musl-cve-2026-40200.diff" ;;
    *) die "no recipe for Rust $RV: add its musl release and Rust's musl patches (src/ci/docker/scripts/musl.sh at its commit)" ;;
esac

sha256() { if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
fetch() {  # URL SHA256 FILE (skip if already there)
    [ -f "$3" ] && [ "$(sha256 "$3")" = "$2" ] && return 0
    curl -fsSL --retry 3 -o "$3.part" "$1" && mv "$3.part" "$3"
    [ "$(sha256 "$3")" = "$2" ] || die "SHA-256 mismatch: $3"
}

# ================================================================================================= #
#   Sources (pinned and signature-checked on the host)
mkdir -p "$DL"
fetch "https://musl.libc.org/releases/musl-$MV.tar.gz" "$MUSL_SHA256" "$DL/musl-$MV.tar.gz"
fetch "https://musl.libc.org/releases/musl-$MV.tar.gz.asc" "$MUSL_ASC_SHA256" "$DL/musl-$MV.tar.gz.asc"
fetch "$MUSL_KEY_URL" "$MUSL_KEY_SHA256" "$DL/musl.pub"
command -v gpg >/dev/null && command -v gpgv >/dev/null || die "needs gpg and gpgv (signature check)"
KR="$(mktemp -d)"; trap 'rm -rf "$KR"' EXIT
KEYINFO="$(gpg --batch --show-keys --with-colons "$DL/musl.pub" 2>/dev/null)"
printf '%s\n' "$KEYINFO" | grep -q "^fpr:::::::::$MUSL_KEY_FPR:" || die "musl.pub is not key $MUSL_KEY_FPR"
gpg --batch --dearmor <"$DL/musl.pub" >"$KR/musl.gpg"
gpgv --keyring "$KR/musl.gpg" --status-fd 3 "$DL/musl-$MV.tar.gz.asc" "$DL/musl-$MV.tar.gz" 3>"$KR/status" 2>/dev/null \
    || die "bad signature: musl-$MV.tar.gz"
grep -q "^\[GNUPG:\] VALIDSIG $MUSL_KEY_FPR " "$KR/status" || die "musl-$MV.tar.gz is not signed by $MUSL_KEY_FPR"
log "musl-$MV.tar.gz: SHA-256 $MUSL_SHA256, good signature by $MUSL_KEY_FPR"
for p in $PATCHES; do [ "$(sha256 "$PATCHDIR/$p")" = "$(patch_sha "$p")" ] || die "patch hash mismatch: $PATCHDIR/$p"; done
fetch "$TC_URL" "$TC_SHA256" "$TGZ"

RUSTUP_LIBC_SHA=none
if [ -n "$SC" ]; then
    [ -f "$SC/libc.a" ] || die "no libc.a in $SC"
    RUSTUP_LIBC_SHA="$(sha256 "$SC/libc.a")"
fi
STAMP="musl-a7-rust 1 rust-$RV musl-$MV $MUSL_SHA256 patches:$(for p in $PATCHES; do printf '%s=%s,' "$p" "$(patch_sha "$p")"; done) tc:$TC_SHA256 cflags:$A7_CFLAGS fma-off:$FMA_OFF rustup-libc:$RUSTUP_LIBC_SHA"
OUT="$ROOT/rust-$RV"
LIBS="libc.a crt1.o crti.o crtn.o rcrt1.o Scrt1.o"
if [ "${MUSL_A7_RUST_FORCE:-0}" != 1 ] && [ "$(cat "$OUT/.musl-a7-rust-stamp" 2>/dev/null)" = "$STAMP" ] \
   && ( cd "$OUT" && for f in $LIBS; do [ -f "lib/$f" ]; done && \
        [ "$(cat .musl-a7-rust-SHA256SUMS)" = "$(for f in $LIBS; do printf '%s  lib/%s\n' "$(sha256 "lib/$f")" "$f"; done)" ] ); then
    log "A7 musl $MV for Rust $RV is current: $OUT/lib"; sed 's/^/  /' "$OUT/.musl-a7-rust-SHA256SUMS" >&2
    echo "$OUT/lib"; exit 0
fi

# ================================================================================================= #
#   Build and check in Docker
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "$IMAGE is missing: run wifi-zx300/build.sh userland once (it builds the image)"
mkdir -p "$ROOT"
NEW="$ROOT/.rust-$RV.new"; rm -rf "$NEW"; mkdir -p "$NEW/lib"
SCMOUNT=(); [ -n "$SC" ] && SCMOUNT=(-v "$SC:/rustup:ro")
log "== building musl $MV (+ Rust $RV's patches) for the Cortex-A7 in $IMAGE"
docker run --rm -i --network none --platform linux/amd64 \
    -v "$DL:/dl:ro" -v "$PATCHDIR:/patches:ro" -v "$(dirname "$TGZ"):/tcdl:ro" -v "$NEW:/out" ${SCMOUNT[@]+"${SCMOUNT[@]}"} \
    -e MV="$MV" -e PATCHES="$PATCHES" -e A7_CFLAGS="$A7_CFLAGS" -e FMA_OFF="$FMA_OFF" -e TC_SHA256="$TC_SHA256" \
    -e MUSL_SHA256="$MUSL_SHA256" -e TGZNAME="$(basename "$TGZ")" -e HAVE_RUSTUP="$([ -n "$SC" ] && echo 1 || echo 0)" \
    -e LC_ALL=C "$IMAGE" bash -s <<'EOS' >&2
set -euo pipefail
echo "$TC_SHA256  /tcdl/$TGZNAME" | sha256sum -c --quiet
mkdir -p /tmp/tc && tar xzf "/tcdl/$TGZNAME" -C /tmp/tc
export PATH="/tmp/tc/arm-linux-musleabihf-cross/bin:$PATH"
T=arm-linux-musleabihf
echo "$MUSL_SHA256  /dl/musl-$MV.tar.gz" | sha256sum -c --quiet
mkdir -p /build && cd /build && tar xzf "/dl/musl-$MV.tar.gz"
for p in $PATCHES; do patch -p1 -d "musl-$MV" <"/patches/$p" >/out/patch.log 2>&1 || { cat /out/patch.log; exit 1; }; echo "   applied $p"; done
cd "musl-$MV"
# Rust's configure call (only CC/AR/RANLIB and CPU flags differ)
CC=$T-gcc AR=$T-ar RANLIB=$T-ranlib CFLAGS="$A7_CFLAGS" \
    ./configure --enable-debug --disable-shared --prefix=/musl-armv7hf >/out/configure.log 2>&1 || { tail -30 /out/configure.log; exit 1; }
grep -qxF "CFLAGS = $A7_CFLAGS" config.mak && grep -qxF 'AOBJS = $(LOBJS)' config.mak \
    && grep -qxF "OPTIMIZE_GLOBS = internal/*.c malloc/*.c string/*.c" config.mak \
    || { echo "configure did not take the expected settings" >&2; cat config.mak; exit 1; }
grep '^CFLAGS_AUTO' config.mak
for f in $FMA_OFF; do [ -f "$f.c" ] || { echo "no $f.c in musl $MV" >&2; exit 1; }; done
printf '%s: CFLAGS_ALL += -U__FP_FAST_FMA\n' "$(for f in $FMA_OFF; do printf 'obj/%s.o obj/%s.lo ' "$f" "$f"; done)" >>config.mak
LIBS="libc.a crt1.o crti.o crtn.o rcrt1.o Scrt1.o"
make -j"$(nproc)" $(for f in $LIBS; do printf 'lib/%s ' "$f"; done) >/out/make.log 2>&1 || { tail -40 /out/make.log; exit 1; }
for f in $LIBS; do install -m 0644 "lib/$f" "/out/lib/$f"; done
cd /out/lib

echo "== checks"
attrs() {  # OBJECT-OR-ARCHIVE...
    for o in "$@"; do $T-readelf -A "$o" | awk -v one="$(basename "$o")" '
        function out() { if (f != "") print f "|" cpu "|" th "|" fp "|" simd "|" div }
        BEGIN { f = ""; if (one !~ /\.a$/) { f = one; cpu = th = fp = simd = div = "-" } }
        /^File: / { out(); f = $2; sub(/.*\(/, "", f); sub(/\)$/, "", f); cpu = th = fp = simd = div = "-" }
        /Tag_CPU_arch:/ { cpu = $2 } /Tag_THUMB_ISA_use:/ { th = $2 } /Tag_FP_arch:/ { fp = $2 }
        /Tag_Advanced_SIMD_arch:/ { simd = $0; sub(/.*: /, "", simd) } /Tag_DIV_use:/ { div = $0; sub(/.*: /, "", div) }
        END { out() }'; done
}
OBJS="libc.a crt1.o crti.o crtn.o rcrt1.o Scrt1.o"
attrs $OBJS >/out/attrs.txt
bad=$(awk -F'|' '$1 != "atomics.lo" && !($2 == "v7" && $3 == "Thumb-2") { print $1 }' /out/attrs.txt)
[ -z "$bad" ] || { echo "not ARMv7 Thumb-2: $bad" >&2; exit 1; }
$T-nm --special-syms $OBJS 2>/dev/null >/tmp/nm.txt
narm=$(awk '$3 ~ /^\$a(\.|$)/' /tmp/nm.txt | wc -l); nthumb=$(awk '$3 ~ /^\$t(\.|$)/' /tmp/nm.txt | wc -l)
[ "$narm" = 0 ] || { echo "$narm ARM-state code regions" >&2; exit 1; }
na7=$(awk -F'|' '$4 == "VFPv4" && $5 ~ /Fused-MAC/ && $6 ~ /integer division/' /out/attrs.txt | wc -l)
echo "   $(wc -l </out/attrs.txt) objects ARMv7 Thumb-2 ($na7 tagged VFPv4 + NEON-FMA + DIV); code regions: $nthumb Thumb, $narm ARM"
fused=$($T-objdump -d libc.a | awk '/file format/ { m = $1 } /\tv(f|fn)m[as]\./ { print m }' | sort -u | tr '\n' ' ')
[ "$fused" = "fma.lo: fmaf.lo: " ] || { echo "fused multiply-adds in: $fused" >&2; exit 1; }
echo "   fused multiply-adds only in ${fused% }"
if [ "$HAVE_RUSTUP" = 1 ]; then
    R=/rustup/libc.a
    paths=$(grep -aoE '/build/musl-[0-9]+\.[0-9]+\.[0-9]+' "$R" | sort -u | tr '\n' ' ')
    [ "$paths" = "/build/musl-$MV " ] || { echo "rustup's libc.a is not (only) musl $MV: $paths" >&2; exit 1; }
    echo "   rustup's libc.a was built from /build/musl-$MV (its DWARF paths)"
    $T-ar t libc.a >/tmp/m.new; $T-ar t "$R" >/tmp/m.rustup
    cmp -s /tmp/m.new /tmp/m.rustup || { echo "member list differs from rustup's libc.a:" >&2; diff /tmp/m.rustup /tmp/m.new >&2 || true; exit 1; }
    echo "   member list = rustup's libc.a ($(wc -l </tmp/m.new) members, same names and order)"
    attrs "$R" >/out/attrs-rustup.txt
    paste -d'#' /out/attrs-rustup.txt <(awk -F'|' 'NR <= '"$(wc -l </tmp/m.new)"'' /out/attrs.txt) | awk -F'#' '
        { split($1, r, "|"); split($2, n, "|")
          if (r[1] != n[1]) { print "order " r[1] " " n[1]; next }
          if (r[4] == "VFPv3-D16") { c++; if (!(n[4] == "VFPv4" && n[5] ~ /Fused-MAC/ && n[6] ~ /integer division/)) print "not A7: " n[1] " " $2 }
          else { a++; print "   asm member " n[1] ": rustup " r[2] "/" r[3] "/fp " r[4] ", here " n[2] "/" n[3] "/fp " n[4] > "/dev/stderr"
                 if (r[2] != n[2] || r[3] != n[3]) print "tags differ: " n[1] }
        }
        END { printf "   %d C members VFPv3-D16 in rustup -> VFPv4/NEON-FMA/DIV here; %d others keep their CPU/Thumb tags\n", c, a > "/dev/stderr" }' >/tmp/tagdiff 2>/out/asm-members.txt
    tail -1 /out/asm-members.txt
    [ ! -s /tmp/tagdiff ] || { cat /tmp/tagdiff >&2; exit 1; }
    for s in __log_data __log2_data __pow_log_data; do
        a=$($T-nm -S libc.a 2>/dev/null | awk -v s="$s" '$3 == "R" && $4 == s {print $2}')
        b=$($T-nm -S "$R" 2>/dev/null | awk -v s="$s" '$3 == "R" && $4 == s {print $2}')
        [ -n "$a" ] && [ "$a" = "$b" ] || { echo "$s is $a bytes, rustup's $b" >&2; exit 1; }
    done
    echo "   libm: __log_data/__log2_data/__pow_log_data have rustup's sizes (non-fma layout)"
fi
sha256sum $(for f in $LIBS; do echo "$f"; done) | sed 's|  |  lib/|' >/out/.musl-a7-rust-SHA256SUMS
EOS
[ -s "$NEW/.musl-a7-rust-SHA256SUMS" ] || die "the build wrote no checksums"
echo "$STAMP" >"$NEW/.musl-a7-rust-stamp"
rm -rf "$OUT"; mv "$NEW" "$OUT"
sed 's/^/  /' "$OUT/.musl-a7-rust-SHA256SUMS" >&2
echo "$OUT/lib"
