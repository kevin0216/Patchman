#!/usr/bin/env bash
# Build a musl sysroot with libc for the NW-ZX300's Cortex-A7
set -euo pipefail
WORK="${ZX300_WIFI_WORK:-/Volumes/Data/patchman-zx300-work/wifi}"
DL="${MUSL_A7_DL:-$WORK/dl/musl}"
VOLUME="${MUSL_A7_VOLUME:-patchman-zx300-wifi-work}"
TC_VOLUME="${MUSL_A7_TC_VOLUME:-$VOLUME}"
IMAGE=patchman-zx300-wifi-build:1     # made by wifi-zx300/build.sh (Ubuntu 22.04 amd64, make, gcc, binutils)
WHAT="${1:-build}"
case "$WHAT" in build|verify) ;; *) echo "usage: $0 [build|verify]" >&2; exit 2 ;; esac

# Exact musl in musl.cc's arm-linux-musleabihf-cross.tgz (its libc.so says 1.2.2-git-50-gb76f37fd)
MUSL_COMMIT=b76f37fd5625d038141b52184956fb4b7838e9a5
MUSL_VERSION=1.2.2-git-50-gb76f37fd
# musl's cgit snapshot of that commit (`./build-musl-a7.sh verify` ties it to the signed v1.2.2)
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
# Built with -U__FP_FAST_FMA: non-fma log/log2/pow like stock
FMA_OFF="src/math/log src/math/log_data src/math/log2 src/math/log2_data src/math/pow"
STAMP="musl-a7 3 $MUSL_COMMIT $TC_SHA256 $A7_CFLAGS internal,malloc,string fma-off:$FMA_OFF"

mkdir -p "$DL"
sha256() {  # GNU sha256sum, or shasum (macOS sha256sum takes other options)
    if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
fetch() {  # fetch URL SHA256 DIR [NAME]: download unless that hash is already there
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
    # Build empties the folder, so only an empty one or our own sysroot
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
# -O2 everywhere, -O3 for internal/malloc/string (like musl.cc)
CC=$T-gcc AR=$T-ar RANLIB=$T-ranlib CFLAGS="$A7_CFLAGS" \
    "$B/src/configure" --target=$T --prefix=/ --syslibdir=/lib --disable-shared \
    --enable-optimize=internal,malloc,string >"$B/configure.log" 2>&1 \
    || { tail -30 "$B/configure.log"; exit 1; }
grep -qxF "CFLAGS = $A7_CFLAGS" config.mak && grep -qxF "OPTIMIZE_GLOBS = internal/*.c malloc/*.c string/*.c" config.mak \
    || { echo "configure did not take the flags" >&2; cat config.mak; exit 1; }
# log, log2, pow and their tables without __FP_FAST_FMA (see the header).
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
# Every object ARMv7 Thumb-2 (atomics.s is v4T, as in musl.cc)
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
# libm as the stock libc computes it (no fused multiply-adds)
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
