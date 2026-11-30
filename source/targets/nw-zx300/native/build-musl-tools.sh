#!/usr/bin/env bash
# Build Patchman's static musl programs for the ZX300's Cortex-A7
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${PATCHMAN_REPO:-$(cd "$HERE/../../../.." && pwd)}"
WORK="${ZX300_WIFI_WORK:-/Volumes/Data/patchman-zx300-work/wifi}"
NETWORK="${ZX300_NETPLAY_WORK:-/Volumes/Data/patchman-zx300-work/ytmusic}"
DL="${MUSL_TOOLS_DL:-$WORK/dl/musl-tools}"
OUT="${MUSL_TOOLS_OUT:-/Volumes/Data/patchman-zx300-work/musl-tools-a7}"
WIFID_DIR="${WIFID_SRC:-$REPO/source/targets/nw-zx300/native}"
VOLUME="${MUSL_A7_VOLUME:-patchman-zx300-wifi-work}"
TC_VOLUME="${MUSL_A7_TC_VOLUME:-$VOLUME}"
A7_SCRIPT="${MUSL_A7_SCRIPT:-$REPO/wifi-zx300/build-musl-a7.sh}"
IMAGE=patchman-zx300-wifi-build:1     # made by wifi-zx300/build.sh

VERIFY=0
[ "${1:-}" = verify ] && { VERIFY=1; shift; }
[ "${1:-}" = build ] && shift
NAMES="${*:-qjs wifid wrapper year-builder}"
for n in $NAMES; do
    case "$n" in qjs|wifid|wrapper|year-builder) ;;
    goto-target) echo "goto-target: its source is not in the tree; the v1.5.1 binary is kept" >&2; exit 2 ;;
    *) echo "usage: $0 [verify] [qjs] [wifid] [wrapper] [year-builder]" >&2; exit 2 ;; esac
done

A7_CFLAGS="-O2 -mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb"
# No FMA contraction (fusing changes JS Date and SQLite date results)
A7_EXTRA="-ffp-contract=off"
QJS_TGZ_NAME=quickjs-ng-0.18.0.tar.gz
QJS_URL=https://github.com/quickjs-ng/quickjs/archive/refs/tags/v0.18.0.tar.gz
QJS_SHA256=28bcd89aa3683fd2a946537e5ce3f11cc46b5cbf3383c7561aaef3df5ff9f1dd      # as in build-qjs.sh
# SQLite 3.54.1 (SQLITE_SOURCE_ID matches the shipped year-builder)
SQLITE_URL=https://sqlite.org/2026/sqlite-amalgamation-3540100.zip
SQLITE_SHA3=92281c86e2957f9b9305890f9ac04204caa7b677cc868dc326d942689df28e30
SQLITE_SHA256=0a9c8e34352dad46006aa82836d5383bff9dc6bc9ce5a60553c05aa30e6ad1f9
SQLITE_DIR=sqlite-amalgamation-3540100
# build-musl-a7.sh output (must match exactly)
MUSL_A7_SUMS="efbca2b9d4aa7e7acc65480d784911dc08223908f4bb53ce916a6caef7d68289  lib/libc.a
3e550512c99f71a75028bfc1664535ee6d773c9cdf906e0205f674c0bc4cf672  lib/crt1.o
e9cff86bee8b0686b2b0e949e7a222d4a17291e3f0f48de5f3978c474953fca4  lib/Scrt1.o
0513565d49f83314bfc2b20b6a860bd5541e1b53e98cd22861348bf26e0070b4  lib/rcrt1.o
76fb11a8caaaee0bbefebf57a26c276e3c88c7ecbe9132a975093f8ae4a5d32e  lib/crti.o
c371c4eb8b67e2a801bd789eb96ffe17713c1152933afad46c137c76f014c4c0  lib/crtn.o"
# Shipped binaries (verify reproduces them with the stock toolchain)
SHIPPED_QJS=c05f7a54b94806567d6ab9f72edcbe985433ad974e6eda8a7cbc52fe4328fa46
SHIPPED_WRAPPER=74715c1c09cdb0c7b034e4b3629eebb04ed49054748e4e60f6101c8f2e8d6e57
SHIPPED_YEAR_BUILDER=152ba6169bf20f434fe1a7cb4f4dc7d53433a61cb9a0da0d9339359690725150
SHIPPED_WIFID=065ae67f6aeaee2f7ec5ff46471556a06193d19d9ff23194a0c4ee1346d38f59
SHIPPED_WIFID_SRC=ceb7bd33d7240be081d613eebe32d8dc4ae28a34a74b51b1a54eda15da9ac1df   # source of shipped wifid

sha256() { if sha256sum --version >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
sha3() { python3 -I -c 'import hashlib,sys; print(hashlib.sha3_256(open(sys.argv[1],"rb").read()).hexdigest())' "$1"; }
fetch() {  # fetch URL SHA256 DIR NAME
    local f="$3/$4"
    [ -f "$f" ] && [ "$(sha256 "$f")" = "$2" ] && return 0
    curl -fsSL --retry 3 -o "$f.part" "$1" && mv "$f.part" "$f"
    [ "$(sha256 "$f")" = "$2" ] || { echo "SHA-256 mismatch: $f" >&2; exit 1; }
}

mkdir -p "$DL" "$OUT"
# Sources setup (read-only)
QJS_TGZ="$NETWORK/dl/$QJS_TGZ_NAME"
if ! { [ -f "$QJS_TGZ" ] && [ "$(sha256 "$QJS_TGZ")" = "$QJS_SHA256" ]; }; then
    fetch "$QJS_URL" "$QJS_SHA256" "$DL" "$QJS_TGZ_NAME"; QJS_TGZ="$DL/$QJS_TGZ_NAME"
fi
fetch "$SQLITE_URL" "$SQLITE_SHA256" "$DL" "$(basename "$SQLITE_URL")"
[ "$(sha3 "$DL/$(basename "$SQLITE_URL")")" = "$SQLITE_SHA3" ] || { echo "SQLite: SHA3-256 is not sqlite.org's" >&2; exit 1; }
WRAP_SRC="$REPO/source/third_party/cinder/cinder-home/src/sony-peq-wrap.c"
YEAR_SRC="$REPO/source/src/library"
for f in "$WRAP_SRC" "$YEAR_SRC/cache-builder.c" "$YEAR_SRC/cache.h" "$WIFID_DIR/wifid.c" "$WIFID_DIR/wifi_conf.h"; do
    [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }
done
echo "wifid.c $(sha256 "$WIFID_DIR/wifid.c")  wifi_conf.h $(sha256 "$WIFID_DIR/wifi_conf.h")"

docker image inspect "$IMAGE" >/dev/null 2>&1 \
    || { echo "$IMAGE is missing: run wifi-zx300/build.sh userland once (it builds the image)" >&2; exit 1; }
if [ -n "${MUSL_A7_SYSROOT:-}" ]; then
    SYSMNT=(-v "$MUSL_A7_SYSROOT:/a7:ro"); A7=/a7
else
    SYSMNT=(-v "$VOLUME:/a7vol:ro"); A7=/a7vol/userland/musl-a7-sysroot
fi
sysroot_ok() {
    docker run --rm --network none --platform linux/amd64 "${SYSMNT[@]}" -e A7="$A7" -e SUMS="$MUSL_A7_SUMS" "$IMAGE" \
        bash -c 'cd "$A7" 2>/dev/null && printf "%s\n" "$SUMS" | sha256sum -c --quiet' >/dev/null 2>&1
}
if ! sysroot_ok; then
    if [ -z "${MUSL_A7_SYSROOT:-}" ] && [ -x "$A7_SCRIPT" ]; then
        echo "== musl-a7 sysroot missing or not current: running $A7_SCRIPT"
        "$A7_SCRIPT"
    fi
    sysroot_ok || { echo "the Cortex-A7 musl sysroot ($A7) is missing or is not build-musl-a7.sh's: run build-musl-a7.sh" >&2; exit 1; }
fi

docker run --rm -i --network none --platform linux/amd64 "${SYSMNT[@]}" -v "$TC_VOLUME:/tc:ro" \
    -v "$QJS_TGZ:/dl/$QJS_TGZ_NAME:ro" -v "$DL/$(basename "$SQLITE_URL"):/dl/sqlite.zip:ro" \
    -v "$WRAP_SRC:/src/wrap/sony-peq-wrap.c:ro" -v "$YEAR_SRC:/src/year:ro" -v "$WIFID_DIR:/src/wifid:ro" \
    -v "$OUT:/o" -e A7="$A7" -e A7_CFLAGS="$A7_CFLAGS" -e A7_EXTRA="$A7_EXTRA" -e NAMES="$NAMES" -e VERIFY="$VERIFY" \
    -e SQLITE_DIR="$SQLITE_DIR" -e SHIPPED_QJS="$SHIPPED_QJS" -e SHIPPED_WRAPPER="$SHIPPED_WRAPPER" \
    -e SHIPPED_YEAR_BUILDER="$SHIPPED_YEAR_BUILDER" -e SHIPPED_WIFID="$SHIPPED_WIFID" \
    -e SHIPPED_WIFID_SRC="$SHIPPED_WIFID_SRC" -e SOURCE_DATE_EPOCH=1735689600 "$IMAGE" bash -s <<'EOS'
set -euo pipefail
TC=/tc/userland/arm-linux-musleabihf-cross
T=arm-linux-musleabihf
export PATH="$TC/bin:$PATH"
[ -x "$TC/bin/$T-gcc" ] || { echo "no musl.cc toolchain at $TC (run wifi-zx300/build.sh userland)" >&2; exit 1; }
B=/tmp/b; rm -rf "$B"; mkdir -p "$B"
mkdir -p /o/unstripped /o/maps /o/proof
tar xzf /dl/quickjs-ng-0.18.0.tar.gz -C "$B"
python3 -I -m zipfile -e /dl/sqlite.zip "$B"      # (the image has no unzip)
SQ="$B/$SQLITE_DIR"
cp /src/wrap/sony-peq-wrap.c "$B/sony-peq-wrap.c"      # compiled under its own name, as shipped

QJS_SRCS="qjs.c gen/repl.c gen/standalone.c quickjs.c quickjs-libc.c libregexp.c libunicode.c dtoa.c"
QJS_FLAGS="-static -D_GNU_SOURCE -fno-ident -ffunction-sections -fdata-sections -Wl,--gc-sections"
WIFID_FLAGS="-static -D_GNU_SOURCE -fno-ident -ffunction-sections -fdata-sections -Wl,--gc-sections"
HAGO=(-DHAGO_REAL='"/system/vendor/sony/bin/hagodaemon.peq-original"'
      -DHAGO_SHIM='"/system/vendor/sony-peq/libsony_peq.so"'
      -DHAGO_DIR='"/system/vendor/sony-peq/preload"'
      -DHAGO_OFF='"/data/sony-peq/off"'
      -DHAGO_OFF_MSC='"/contents/peq_off"')
SQL_DEFS="-DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DEFAULT_MEMSTATUS=0 -DSQLITE_TEMP_STORE=3"

# build NAME KIND OUTPUT (KIND stock = as shipped, a7 = Cortex-A7 build)
build() {
    local name=$1 kind=$2 out=$3 cc opt map=()
    if [ "$kind" = stock ]; then cc=($T-gcc); else cc=($T-gcc -B"$A7/lib/" $A7_CFLAGS $A7_EXTRA); map=(-Wl,-Map="/o/maps/$name.map"); fi
    case "$name" in
    qjs)          [ "$kind" = stock ] && opt=-O2 || opt=
                  ( cd "$B/quickjs-0.18.0" && "${cc[@]}" $QJS_FLAGS $opt "${map[@]}" -o "$out" $QJS_SRCS -lm -lpthread -latomic ) ;;
    wifid)        [ "$kind" = stock ] && opt=-Os || opt=
                  ( cd /src/wifid && "${cc[@]}" $WIFID_FLAGS $opt "${map[@]}" -o "$out" wifid.c ) ;;
    wrapper)      [ "$kind" = stock ] && opt=-Os || opt=
                  ( cd "$B" && "${cc[@]}" -static $opt "${HAGO[@]}" "${map[@]}" -o "$out" sony-peq-wrap.c ) ;;
    year-builder) [ "$kind" = stock ] && opt=-O2 || opt=
                  ( cd /src/year && "${cc[@]}" -static $opt $SQL_DEFS -I"$SQ" "${map[@]}" -o "$out" cache-builder.c "$SQ/sqlite3.c" ) ;;
    esac
}
shipped() { case "$1" in qjs) echo "$SHIPPED_QJS";; wifid) echo "$SHIPPED_WIFID";; wrapper) echo "$SHIPPED_WRAPPER";; year-builder) echo "$SHIPPED_YEAR_BUILDER";; esac; }

if [ "$VERIFY" = 1 ]; then
    mkdir -p /o/stock
    for n in $NAMES; do
        if [ "$n" = wifid ] && [ "$(sha256sum /src/wifid/wifid.c | cut -d' ' -f1)" != "$SHIPPED_WIFID_SRC" ]; then
            echo "== verify wifid: skipped (wifid.c is not the source of the shipped bin/wifid)"; continue
        fi
        echo "== verify $n: stock toolchain, shipped flags"
        build "$n" stock "/o/stock/$n"
        [ "$n" = wrapper ] || $T-strip "/o/stock/$n"      # the v1.5.1 wrapper shipped unstripped
        got=$(sha256sum "/o/stock/$n" | cut -d' ' -f1)
        [ "$got" = "$(shipped "$n")" ] || { echo "   $n: $got is not the shipped $(shipped "$n")" >&2; exit 1; }
        echo "   byte-identical to the shipped $n ($got)"
    done
fi

for n in $NAMES; do
    echo "== $n: $A7_CFLAGS $A7_EXTRA, libc from $A7/lib"
    build "$n" a7 "/o/unstripped/$n"
    $T-strip -o "/o/$n" "/o/unstripped/$n"
    # Proof files
    {
        echo "# $T-readelf -A unstripped/$n"; $T-readelf -A "/o/unstripped/$n"
        echo; echo "# program headers"; $T-readelf -h -l "/o/unstripped/$n" | grep -E 'Type:|Flags:|INTERP|DYNAMIC|LOAD'
    } >"/o/proof/$n.attributes.txt"
    grep -q 'Tag_CPU_arch: v7' "/o/proof/$n.attributes.txt" && grep -q 'Tag_Advanced_SIMD_arch: NEON' "/o/proof/$n.attributes.txt" \
        && grep -q 'Tag_DIV_use: Allowed in v7-A' "/o/proof/$n.attributes.txt" && grep -q 'Tag_THUMB_ISA_use: Thumb-2' "/o/proof/$n.attributes.txt" \
        || { echo "$n: not tagged ARMv7/NEON/DIV" >&2; cat "/o/proof/$n.attributes.txt" >&2; exit 1; }
    ! grep -q INTERP "/o/proof/$n.attributes.txt" || { echo "$n: has an interpreter, not static" >&2; exit 1; }
    # Every archive member and start file, by the real path it was taken from.
    grep -E '^/[^ ]+\.a\(' "/o/maps/$n.map" | sed 's/(.*//' | xargs -r -n1 realpath -m | sort | uniq -c >"$B/$n.members"
    grep -E '^LOAD /' "/o/maps/$n.map" | awk '{print $2}' | xargs -r -n1 realpath -m | grep -E '\.o$' >"$B/$n.objs" || true
    libc_a7=$(awk -v w="$(realpath -m "$A7/lib/libc.a")" '$2 == w {print $1}' "$B/$n.members")
    if [ -z "$libc_a7" ] || grep -E '/libc\.a$' "$B/$n.members" | grep -vqF "$(realpath -m "$A7/lib/libc.a")"; then
        echo "$n: libc.a members not (only) from $A7/lib" >&2; cat "$B/$n.members" >&2; exit 1
    fi
    for c in rcrt1.o crti.o crtn.o; do
        grep -qxF "$(realpath -m "$A7/lib/$c")" "$B/$n.objs" || { echo "$n: $c not from $A7/lib" >&2; cat "$B/$n.objs" >&2; exit 1; }
    done
    # Code regions by state, and the functions holding ARM-state code
    $T-nm -n --special-syms "/o/unstripped/$n" >"$B/$n.nm"
    { echo "# code regions (mapping symbols) in unstripped/$n: $(awk '$3 ~ /^\$t(\.|$)/' "$B/$n.nm" | wc -l) Thumb, $(awk '$3 ~ /^\$a(\.|$)/' "$B/$n.nm" | wc -l) ARM"
      echo "# archive members linked (count, archive):"; sed 's/^/  /' "$B/$n.members"
      echo "# objects linked:"; sed 's/^/   /' "$B/$n.objs"
      echo "# ARM-state code regions, by the function they are in:"
      awk '$2 ~ /^[tTwW]$/ && $3 !~ /^\$/ { fa[++nf] = $1 ""; fname[nf] = $3; next }
           $3 ~ /^\$a(\.|$)/ { aa[++na] = $1 "" }
           END { for (j = 1; j <= na; j++) { best = "?"; for (i = 1; i <= nf; i++) if (fa[i] <= aa[j]) best = fname[i]; else break; hit[best]++ }
                 for (k in hit) print "   " k }' "$B/$n.nm" | sort
    } >"/o/proof/$n.arm-state.txt"
    # Fused multiply-adds left
    $T-objdump -d "/o/unstripped/$n" | awk '/^[0-9a-f]+ <.*>:$/ { fn = $2 } /\tv(f|fn)m[as]\./ { print fn }' \
        | sort | uniq -c >"/o/proof/$n.fma.txt"
    printf '   %s: %s bytes stripped (%s unstripped); libc.a members from the A7 libc: %s; %s\n' "$n" \
        "$(stat -c %s "/o/$n")" "$(stat -c %s "/o/unstripped/$n")" "$libc_a7" "$(head -1 "/o/proof/$n.arm-state.txt" | sed 's/^# //'); fma in: $(awk '{printf "%s ", $2}' "/o/proof/$n.fma.txt")"
done
cd /o && sha256sum $(for n in qjs wifid wrapper year-builder; do [ -f "$n" ] && echo "$n" "unstripped/$n"; done) >SHA256SUMS
cat SHA256SUMS
EOS
echo "out: $OUT"
