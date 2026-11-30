#!/usr/bin/env bash
# build-musl-a7.sh — a musl sysroot whose libc is built for the NW-ZX300's own CPU.
#
#   ./build-musl-a7.sh           build (or, if it is already there and current, check) the sysroot
#   ./build-musl-a7.sh verify    first prove the source: tie the pinned snapshot to musl's gpg-signed
#                                release through musl's git (needs git, gpg, gpgv here), and rebuild it
#                                with musl's default flags, which must give musl.cc's libc.a and crt*.o
#                                byte for byte (same source, same configuration, same compiler)
#
# Meant to sit beside wifi-zx300/build.sh. The musl.cc arm-linux-musleabihf cross compiler that
# build.sh fetches (GCC 11.2.1) ships a libc.a and crt*.o compiled for its default target, ARMv5TE in
# ARM state (-mcpu=arm10e): no Thumb-2, no NEON, no hardware divide, VFPv2 only. The ZX300's MT8590
# is a Cortex-A7 (ARMv7-A, Thumb-2, NEON, VFPv4 with FMA, SDIV/UDIV in ARM and Thumb). This rebuilds
# the toolchain's own musl (the same commit, 1.2.2-git-50-gb76f37fd as its libc.so says, with the
# same headers) with
#
#   CFLAGS="-O2 -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb"
#
# keeping musl's (and musl.cc's) -O3 for src/{internal,malloc,string} and every other setting as
# musl.cc had it. One exception keeps libm's results bit for bit those of the stock libc: with
# -mfpu=neon-vfpv4 GCC predefines __FP_FAST_FMA, and musl's src/math/log.c, log2.c and pow.c (with the
# tables in log_data.c and log2_data.c, whose layout follows the same macro) then take a different
# algorithm built on fma(). It is just as accurate, but rounds differently from the stock build in the
# last bit for about 1 input in 25k-200k (found by comparing qjs's Math.log/log2/** old vs new). Those
# five files are compiled with -U__FP_FAST_FMA (FMA_OFF below), so they use the same code path as
# musl.cc's ARMv5TE build; the check after the build requires the tables to have the stock size and no
# fused multiply-add outside fma.c/fmaf.c. (musl compiles -std=c99, so GCC never contracts a*b+c itself.)
#
# The script assembles a copy of the toolchain's sysroot (arm-linux-musleabihf/{include,lib})
# with libc.a, crt1.o, Scrt1.o, rcrt1.o, crti.o, crtn.o and musl's empty stub archives replaced. Only
# static libraries are built: the copy keeps musl.cc's libc.so (unused by the static Patchman tools).
#
# Linking against it with the stock musl.cc gcc: -B, not --sysroot. This gcc searches its tool
# directory (<toolchain>/arm-linux-musleabihf/lib, which is also musl.cc's sysroot) before any
# --sysroot, so with --sysroot alone crt*.o and libc.a still come from musl.cc; and it looks for
# headers in $SYSROOT/usr/include, which this layout does not have. -B puts the new lib/ first for
# startfiles and for -l libraries alike:
#
#   arm-linux-musleabihf-gcc -B$SYSROOT/lib/ -static -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb ...
#
# Headers keep coming from the toolchain's own include/, byte-identical to the new ones (checked below).
# Still ARMv5TE after this: GCC's own libgcc.a/libgcc_eh.a, crtbegin*.o/crtend*.o and libstdc++.a,
# which live in the toolchain, not in musl (for C programs: the 64-bit division and double->int64 helpers).
#
# The sysroot has headers whose names differ only in case (linux/netfilter/xt_MARK.h, xt_mark.h, ...),
# so it must live on a case-sensitive file system: by default in the Docker volume next to the
# toolchain that wifi-zx300/container/userland.sh unpacks; on a Mac, a case-sensitive APFS disk image works
# for a host copy (hdiutil create -type SPARSE -fs 'Case-sensitive APFS' ...).
#
#   ZX300_WIFI_WORK     where dl/ lives                   (default /Volumes/Data/patchman-zx300-work/wifi)
#   MUSL_A7_DL          downloads                         (default $ZX300_WIFI_WORK/dl/musl)
#   MUSL_A7_VOLUME      Docker volume for the sysroot     (default patchman-zx300-wifi-work, at
#                       userland/musl-a7-sysroot, i.e. /work/userland/musl-a7-sysroot in userland.sh)
#   MUSL_A7_TC_VOLUME   Docker volume holding the unpacked toolchain at userland/arm-linux-musleabihf-cross,
#                       mounted read-only (default $MUSL_A7_VOLUME); if it is not there, the pinned
#                       musl.cc tarball is fetched into $MUSL_A7_DL and unpacked inside the container
#   MUSL_A7_SYSROOT     a case-sensitive host directory to build the sysroot in instead of the volume
#                       (empty, or a sysroot this script made: anything else in it is refused, not deleted)
#   MUSL_A7_FORCE=1     rebuild even when the sysroot is already current
#
# Verify: './build-musl-a7.sh verify' (source chain and stock rebuild, above); the build itself checks
# the headers, every object's ARMv7/Thumb-2 tags, no ARM-state code, the libm tables and fused
# multiply-adds, and writes .musl-a7-SHA256SUMS. wifi-zx300/tests/musl-a7/ links and runs a libc test
# old vs new under qemu; source/tests/zx300-musl-tools/ compares the tools linked against it (math.js:
# Math.log/log2/pow bit for bit against the shipped ARMv5TE qjs). The containers need no network
# (downloads are fetched and checked here, on the host).
set -euo pipefail
WORK="${ZX300_WIFI_WORK:-/Volumes/Data/patchman-zx300-work/wifi}"
DL="${MUSL_A7_DL:-$WORK/dl/musl}"
VOLUME="${MUSL_A7_VOLUME:-patchman-zx300-wifi-work}"
TC_VOLUME="${MUSL_A7_TC_VOLUME:-$VOLUME}"
IMAGE=patchman-zx300-wifi-build:1     # made by wifi-zx300/build.sh (Ubuntu 22.04 amd64, make, gcc, binutils)
WHAT="${1:-build}"
case "$WHAT" in build|verify) ;; *) echo "usage: $0 [build|verify]" >&2; exit 2 ;; esac

# The exact musl in musl.cc's arm-linux-musleabihf-cross.tgz: its libc.so says 1.2.2-git-50-gb76f37fd.
MUSL_COMMIT=b76f37fd5625d038141b52184956fb4b7838e9a5
MUSL_VERSION=1.2.2-git-50-gb76f37fd
# musl's official cgit snapshot of that commit. Hash taken 2026-11-30; its tree was checked to equal
# `git archive $MUSL_COMMIT` from git.musl-libc.org, and that commit descends (50 commits) from
# v1.2.2, whose tree equals the gpg-signed musl-1.2.2.tar.gz (`./build-musl-a7.sh verify` redoes it).
MUSL_SNAP_URL=https://git.musl-libc.org/cgit/musl/snapshot/musl-$MUSL_COMMIT.tar.gz
MUSL_SNAP_SHA256=b65870590770e068c41d6f19d04f65588d52c546360bba78a72d67ac17e62903
MUSL_REL_URL=https://musl.libc.org/releases/musl-1.2.2.tar.gz
MUSL_REL_SHA256=9b969322012d796dc23dda27a35866034fa67d8fb67e0e2c45c913c3d43219dd
MUSL_ASC_SHA256=706094dc74fd589b74e3ce5a6ef7ccc29489e9a2a78a6539989f6468000c71ae
MUSL_KEY_URL=https://musl.libc.org/musl.pub
MUSL_KEY_SHA256=bf6baaa63c2c4958636850a24bb9d2d514c8b6a1b3ab9c08f3b75910fb6f57be
MUSL_KEY_FPR=836489290BB6B70F99FFDA0556BCDB593020450F      # musl libc <musl@libc.org>
TC_URL=https://musl.cc/arm-linux-musleabihf-cross.tgz
TC_SHA256=11e155a090789c854afb5d91e57c81f441ccdb92f7f277789c3a6d5884a68e58   # as in wifi-zx300/build.sh
A7_CFLAGS="-O2 -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb"
# Compiled with -U__FP_FAST_FMA (see the header): musl's non-fma log/log2/pow, as in the stock libc.
FMA_OFF="src/math/log src/math/log_data src/math/log2 src/math/log2_data src/math/pow"
STAMP="musl-a7 3 $MUSL_COMMIT $TC_SHA256 $A7_CFLAGS internal,malloc,string fma-off:$FMA_OFF"

mkdir -p "$DL"
sha256() {  # GNU sha256sum, or shasum (macOS: its own sha256sum takes other options)
    if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
fetch() {  # fetch URL SHA256 DIR [NAME]: download unless a file with that hash is already there
    local f; f="$3/${4:-$(basename "$1")}"
    [ -f "$f" ] && [ "$(sha256 "$f")" = "$2" ] && return 0
    curl -fsSL --retry 3 -o "$f.part" "$1" && mv "$f.part" "$f"
    [ "$(sha256 "$f")" = "$2" ] || { echo "SHA-256 mismatch: $f" >&2; exit 1; }
}
fetch "$MUSL_SNAP_URL" "$MUSL_SNAP_SHA256" "$DL"

if [ "$WHAT" = verify ]; then
    command -v git >/dev/null && command -v gpgv >/dev/null && command -v gpg >/dev/null \
        || { echo "verify needs git, gpg and gpgv on this machine" >&2; exit 1; }
    fetch "$MUSL_REL_URL" "$MUSL_REL_SHA256" "$DL"
    fetch "$MUSL_REL_URL.asc" "$MUSL_ASC_SHA256" "$DL"
    fetch "$MUSL_KEY_URL" "$MUSL_KEY_SHA256" "$DL"
    V="$(mktemp -d)"; trap 'rm -rf "$V"' EXIT
    gpg --dearmor <"$DL/musl.pub" >"$V/musl.gpg"
    gpg --show-keys --with-colons "$DL/musl.pub" >"$V/key.txt"
    grep -q "^fpr:::::::::$MUSL_KEY_FPR:" "$V/key.txt" || { echo "musl.pub is not key $MUSL_KEY_FPR" >&2; exit 1; }
    gpgv --keyring "$V/musl.gpg" "$DL/musl-1.2.2.tar.gz.asc" "$DL/musl-1.2.2.tar.gz"
    git clone -q --bare https://git.musl-libc.org/git/musl "$V/musl.git"
    [ "$(git -C "$V/musl.git" describe --tags --abbrev=40 "$MUSL_COMMIT")" = "v1.2.2-50-g$MUSL_COMMIT" ] \
        || { echo "$MUSL_COMMIT is not v1.2.2 + 50 commits" >&2; exit 1; }
    mkdir -p "$V/rel" "$V/snap" "$V/g122" "$V/gcommit"
    tar xzf "$DL/musl-1.2.2.tar.gz" -C "$V/rel" --strip-components=1
    tar xzf "$DL/musl-$MUSL_COMMIT.tar.gz" -C "$V/snap" --strip-components=1
    git -C "$V/musl.git" archive v1.2.2 | tar x -C "$V/g122"
    git -C "$V/musl.git" archive "$MUSL_COMMIT" | tar x -C "$V/gcommit"
    diff -r "$V/rel" "$V/g122" >/dev/null && diff -r "$V/snap" "$V/gcommit" >/dev/null \
        || { echo "snapshot or release does not match musl's git" >&2; exit 1; }
    echo "verified: signed musl-1.2.2 == git v1.2.2 -> 50 commits -> $MUSL_COMMIT == snapshot"
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 \
    || { echo "$IMAGE is missing: run wifi-zx300/build.sh userland once (it builds the image)" >&2; exit 1; }
TC_DIR=/tc/userland/arm-linux-musleabihf-cross
if ! docker run --rm --network none --platform linux/amd64 -v "$TC_VOLUME:/tc:ro" "$IMAGE" test -x "$TC_DIR/bin/arm-linux-musleabihf-gcc"; then
    fetch "$TC_URL" "$TC_SHA256" "$DL"
fi
if [ -n "${MUSL_A7_SYSROOT:-}" ]; then
    mkdir -p "$MUSL_A7_SYSROOT"
    # The build empties the folder first: only an empty one or an earlier sysroot of this script.
    if [ -n "$(ls -A "$MUSL_A7_SYSROOT")" ] && [ ! -f "$MUSL_A7_SYSROOT/.musl-a7-stamp" ]; then
        echo "$MUSL_A7_SYSROOT is not empty and holds no musl-a7 sysroot: refusing to empty it" >&2; exit 1
    fi
    : >"$MUSL_A7_SYSROOT/.case-probe-$$"
    if [ -e "$MUSL_A7_SYSROOT/.CASE-PROBE-$$" ]; then
        rm -f "$MUSL_A7_SYSROOT/.case-probe-$$"; echo "$MUSL_A7_SYSROOT is on a case-insensitive file system" >&2; exit 1
    fi
    rm -f "$MUSL_A7_SYSROOT/.case-probe-$$"
    DEST=(-v "$MUSL_A7_SYSROOT:/dest"); SUB=.
else
    DEST=(-v "$VOLUME:/dest"); SUB=userland/musl-a7-sysroot
fi

docker run --rm -i --network none --platform linux/amd64 -v "$DL:/dl:ro" -v "$TC_VOLUME:/tc:ro" "${DEST[@]}" \
    -e MUSL_COMMIT="$MUSL_COMMIT" -e MUSL_VERSION="$MUSL_VERSION" -e A7_CFLAGS="$A7_CFLAGS" -e FMA_OFF="$FMA_OFF" \
    -e STAMP="$STAMP" -e SUB="$SUB" -e TC_DIR="$TC_DIR" -e TC_SHA256="$TC_SHA256" \
    -e FORCE="${MUSL_A7_FORCE:-0}" -e VERIFY="$([ "$WHAT" = verify ] && echo 1 || echo 0)" \
    -e SOURCE_DATE_EPOCH=1735689600 "$IMAGE" bash -s <<'EOS'
set -euo pipefail
SYS="/dest/$SUB"; mkdir -p "$SYS"
TC="$TC_DIR"
if [ ! -x "$TC/bin/arm-linux-musleabihf-gcc" ]; then
    echo "$TC_SHA256  /dl/arm-linux-musleabihf-cross.tgz" | sha256sum -c --quiet
    mkdir -p /tmp/tc && tar xzf /dl/arm-linux-musleabihf-cross.tgz -C /tmp/tc
    TC=/tmp/tc/arm-linux-musleabihf-cross
fi
export PATH="$TC/bin:$PATH"
T=arm-linux-musleabihf
# The commit really is the toolchain's musl?
strings "$TC/$T/lib/libc.so" >/tmp/libc.so.strings
grep -qx "$MUSL_VERSION" /tmp/libc.so.strings || { echo "toolchain musl is not $MUSL_VERSION" >&2; exit 1; }
STOCK="libc.a crt1.o Scrt1.o rcrt1.o crti.o crtn.o"
if [ "$VERIFY" = 1 ]; then
    echo "== verify: musl's default configuration rebuilds musl.cc's own $STOCK"
    R=/tmp/musl-stock; rm -rf "$R"; mkdir -p "$R/src" "$R/obj"
    tar xzf "/dl/musl-$MUSL_COMMIT.tar.gz" -C "$R/src" --strip-components=1
    ( cd "$R/obj" && CC=$T-gcc "$R/src/configure" --target=$T --prefix=/ --disable-shared \
        && mkdir -p obj/src/internal && printf '#define VERSION "%s"\n' "$MUSL_VERSION" >obj/src/internal/version.h \
        && make -j"$(nproc)" $(for f in $STOCK; do printf 'lib/%s ' "$f"; done) ) >"$R/log" 2>&1 || { tail -30 "$R/log"; exit 1; }
    for f in $STOCK; do cmp "$R/obj/lib/$f" "$TC/$T/lib/$f" || { echo "stock rebuild differs: $f" >&2; exit 1; }; done
    echo "   byte-identical to the toolchain's: $STOCK"
fi
if [ "$FORCE" != 1 ] && [ "$(cat "$SYS/.musl-a7-stamp" 2>/dev/null)" = "$STAMP" ] \
   && (cd "$SYS" && sha256sum -c --quiet .musl-a7-SHA256SUMS); then
    echo "== musl-a7 sysroot is current: $SYS"; cat "$SYS/.musl-a7-SHA256SUMS"; exit 0
fi
echo "== musl $MUSL_VERSION, CFLAGS=$A7_CFLAGS"
B=/tmp/musl-a7; rm -rf "$B"; mkdir -p "$B/src" "$B/obj" "$B/inst"
tar xzf "/dl/musl-$MUSL_COMMIT.tar.gz" -C "$B/src" --strip-components=1
cd "$B/obj"
# musl.cc built musl with musl's defaults: -Os, and -O3 for src/{internal,malloc,string}/*.c (its libc.a
# says so: 91 members "Aggressive Speed", the rest "Aggressive Size"). Given an -O in CFLAGS, musl drops
# that split unless asked, so ask: -O2 everywhere (the CFLAGS above), -O3 for the same 91 members.
CC=$T-gcc AR=$T-ar RANLIB=$T-ranlib CFLAGS="$A7_CFLAGS" \
    "$B/src/configure" --target=$T --prefix=/ --syslibdir=/lib --disable-shared \
    --enable-optimize=internal,malloc,string >"$B/configure.log" 2>&1 \
    || { tail -30 "$B/configure.log"; exit 1; }
grep -qxF "CFLAGS = $A7_CFLAGS" config.mak && grep -qxF "OPTIMIZE_GLOBS = internal/*.c malloc/*.c string/*.c" config.mak \
    || { echo "configure did not take the flags" >&2; cat config.mak; exit 1; }
# log, log2, pow and their tables without __FP_FAST_FMA (header): a target-specific addition, the way
# musl's own Makefile adds -O3 or -fPIC to some objects (.o and .lo, whichever libc.a is made of).
for f in $FMA_OFF; do [ -f "$B/src/$f.c" ] || { echo "no $f.c in musl" >&2; exit 1; }; done
printf '%s: CFLAGS_ALL += -U__FP_FAST_FMA\n' "$(for f in $FMA_OFF; do printf 'obj/%s.o obj/%s.lo ' "$f" "$f"; done)" >>config.mak
# The snapshot has no .git: give version.h the same string git describe gave musl.cc.
mkdir -p obj/src/internal && printf '#define VERSION "%s"\n' "$MUSL_VERSION" >obj/src/internal/version.h
make -j"$(nproc)" >"$B/make.log" 2>&1 || { tail -40 "$B/make.log"; exit 1; }
make install DESTDIR="$B/inst" >>"$B/make.log" 2>&1 || { tail -20 "$B/make.log"; exit 1; }

echo "== headers: musl's install vs the toolchain's"
n=0; while IFS= read -r h; do
    cmp -s "$B/inst/include/$h" "$TC/$T/include/$h" || { echo "differs: include/$h" >&2; exit 1; }; n=$((n+1))
done < <(cd "$B/inst/include" && find . -type f | sed 's|^\./||' | sort)
echo "   all $n musl headers identical"

echo "== sysroot: $SYS"
find "$SYS" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
cp -a "$TC/$T/include" "$TC/$T/lib" "$SYS/"
LIBS="libc.a crt1.o Scrt1.o rcrt1.o crti.o crtn.o"
STUBS="libcrypt.a libdl.a libm.a libpthread.a libresolv.a librt.a libutil.a libxnet.a"
for f in $LIBS $STUBS; do
    [ -f "$B/inst/lib/$f" ] || { echo "musl did not install lib/$f" >&2; exit 1; }
    install -m 0644 "$B/inst/lib/$f" "$SYS/lib/$f"
done
# Every object ARMv7 with Thumb-2 (GCC 11 writes -mcpu=cortex-a7 as Tag_CPU_name "7-A"/"7VE" with
# VFPv4, NEON with FMA and Tag_DIV_use), and no ARM-state code ($a mapping symbols) left anywhere.
# atomics.s switches .arch itself (armv6t2/armv7-a) and comes out tagged v4T, as in musl.cc's build.
OBJS="$SYS/lib/libc.a $(for f in crt1.o Scrt1.o rcrt1.o crti.o crtn.o; do printf '%s ' "$SYS/lib/$f"; done)"
$T-readelf -S "$SYS/lib/libc.a" >/tmp/sec.txt; $T-readelf -A $OBJS >/tmp/attr.txt; $T-nm --special-syms $OBJS 2>/dev/null >/tmp/nm.txt
if grep -q '\.debug_' /tmp/sec.txt; then echo "libc.a has debug info" >&2; exit 1; fi
bad=$(awk '/^File: /{ if (f != "" && !(t && v)) print f; f = $2; t = v = 0 }
           /Tag_THUMB_ISA_use: Thumb-2/{ t = 1 } /Tag_CPU_arch: v7$/{ v = 1 }
           END { if (!(t && v)) print f }' /tmp/attr.txt | grep -v '(atomics\.lo)$' || true)
[ -z "$bad" ] || { echo "not ARMv7/Thumb-2: $bad" >&2; exit 1; }
narm=$(awk '$3 ~ /^\$a(\.|$)/' /tmp/nm.txt | wc -l); nthumb=$(awk '$3 ~ /^\$t(\.|$)/' /tmp/nm.txt | wc -l)
[ "$narm" = 0 ] || { echo "$narm ARM-state code regions left" >&2; exit 1; }
echo "   $(grep -c '^File: ' /tmp/attr.txt) objects ARMv7 Thumb-2 (VFPv4/NEON-FMA/DIV: $(grep -c 'Tag_DIV_use: Allowed in v7-A with integer division' /tmp/attr.txt)); code regions: $nthumb Thumb, $narm ARM"
# libm as the stock libc computes it: the log/log2/pow tables have the stock (non-fma) layout, and
# fused multiply-adds are only in fma()/fmaf() themselves.
for s in __log_data __log2_data __pow_log_data; do
    a=$($T-nm -S "$SYS/lib/libc.a" 2>/dev/null | awk -v s="$s" '$3 == "R" && $4 == s {print $2}')
    b=$($T-nm -S "$TC/$T/lib/libc.a" 2>/dev/null | awk -v s="$s" '$3 == "R" && $4 == s {print $2}')
    [ -n "$a" ] && [ "$a" = "$b" ] || { echo "$s is $a bytes, the stock libc's $b" >&2; exit 1; }
done
fused=$($T-objdump -d "$SYS/lib/libc.a" | awk '/file format/ { m = $1 } /\tv(f|fn)m[as]\./ { print m }' | sort -u | tr '\n' ' ')
[ "$fused" = "fma.lo: fmaf.lo: " ] || [ "$fused" = "fma.o: fmaf.o: " ] || { echo "fused multiply-adds in: $fused" >&2; exit 1; }
echo "   libm: log/log2/pow tables as in the stock libc; fused multiply-adds only in ${fused% }"
cp "$B/configure.log" "$SYS/.musl-a7-configure.log"
( cd "$SYS" && sha256sum $(for f in $LIBS; do echo lib/$f; done) >.musl-a7-SHA256SUMS && cat .musl-a7-SHA256SUMS )
echo "$STAMP" >"$SYS/.musl-a7-stamp"
EOS
