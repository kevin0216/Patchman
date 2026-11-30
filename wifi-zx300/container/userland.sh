#!/usr/bin/env bash
# Wi-Fi programs beside the modules, static musl (in the build container)
set -euo pipefail
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1735689600}"   # no build date in the output
SRC=/src DL=/dl OUT=/out
W="${USERLAND_WORK:-/work/userland}"; P="$W/prefix"
mkdir -p "$W" "$P"

MUSL="${MUSL_TOOLCHAIN:-$W/arm-linux-musleabihf-cross}"
[ -x "$MUSL/bin/arm-linux-musleabihf-gcc" ] || tar xzf "$DL/musl/arm-linux-musleabihf-cross.tgz" -C "$(dirname "$MUSL")"
export PATH="$MUSL/bin:$PATH"

A7="-mcpu=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -mthumb"
SYS="${A7_SYSROOT:-$W/musl-a7-sysroot}"
# Sysroot must be build-musl-a7.sh's, for these flags, and intact
grep -qF -- "$A7" "$SYS/.musl-a7-stamp" 2>/dev/null && (cd "$SYS" && sha256sum -c --quiet .musl-a7-SHA256SUMS) \
    || { echo "no Cortex-A7 musl sysroot at $SYS: run ../build-musl-a7.sh first" >&2; exit 1; }
# -B, not --sysroot (gcc searches its own ARMv5TE lib/ first)
CC="arm-linux-musleabihf-gcc -B$SYS/lib/ $A7"
echo "== CC=$CC"

OSSL=openssl-3.5.9; WPAV=wpa_supplicant-2.12
echo "== $OSSL"
if [ "$(cat "$P/.openssl" 2>/dev/null)" != "$OSSL $A7" ]; then
    rm -rf "$P" "$W/$OSSL" && mkdir -p "$P"
    tar xzf "$DL/src/$OSSL.tar.gz" -C "$W"
    # linux-armv4 leaves -march to the caller (ARMv7 flags build NEON code)
    ( cd "$W/$OSSL" && ./Configure linux-armv4 no-shared no-tests no-engine no-dso -static \
          --prefix="$P" --cross-compile-prefix=arm-linux-musleabihf- -B"$SYS/lib/" $A7 \
          && perl configdata.pm -d && make -j"$(nproc)" && make install_sw ) >"$W/openssl.log" 2>&1 \
        || { tail -30 "$W/openssl.log"; exit 1; }
    arch="$(printf '#include "arm_arch.h"\n__ARM_ARCH__ __ARM_MAX_ARCH__\n' \
            | arm-linux-musleabihf-gcc $A7 -E -P -I"$W/$OSSL/crypto" - | tail -1)"
    [ "$arch" = "7 7" ] || { echo "OpenSSL sees ARM arch '$arch', not '7 7'" >&2; exit 1; }
    echo "   OpenSSL __ARM_ARCH__ __ARM_MAX_ARCH__ = $arch; $(grep -E '^CFLAGS=' "$W/$OSSL/Makefile")"
    [ -d "$P/lib32" ] && [ ! -e "$P/lib" ] && ln -s lib32 "$P/lib"
    echo "$OSSL $A7" >"$P/.openssl"
fi

echo "== libnl-tiny (for wpa_supplicant)"
T="$W/libnl-tiny"
rm -rf "$T" && cp -a "$DL/src/libnl-tiny" "$T"
( cd "$T" && mkdir -p obj && for f in attr cache cache_mngt error genl genl_ctrl genl_family genl_mngt handlers msg nl object socket unl; do
      $CC -O2 -Iinclude -c "$f.c" -o "obj/$f.o"; done && arm-linux-musleabihf-ar rcs libnl-tiny.a obj/*.o ) >"$W/libnl-tiny.log" 2>&1 \
    || { tail -30 "$W/libnl-tiny.log"; exit 1; }

echo "== $WPAV"
WPA="$W/$WPAV"
rm -rf "$WPA" && tar xzf "$DL/src/$WPAV.tar.gz" -C "$W"
cat >"$WPA/wpa_supplicant/.config" <<'EOF'
CONFIG_DRIVER_NL80211=y
CONFIG_LIBNL_TINY=y
CONFIG_TLS=openssl
CONFIG_CTRL_IFACE=y
CONFIG_BACKEND=file
CONFIG_SAE=y
CONFIG_IEEE80211W=y
CONFIG_OWE=y
CONFIG_WPS=y
CONFIG_GETRANDOM=y
CONFIG_IEEE8021X_EAPOL=y
CONFIG_EAP_PEAP=y
CONFIG_EAP_TTLS=y
CONFIG_EAP_MSCHAPV2=y
CONFIG_EAP_GTC=y
EOF
# wpa_supplicant's own CFLAGS (-MMD -O2 -Wall -g) stay, link map per program for the check below
make -C "$WPA/wpa_supplicant" -j"$(nproc)" CC="$CC" EXTRA_CFLAGS="-I$T/include -I$P/include -D_GNU_SOURCE" \
    LDFLAGS="-static -L$T -L$P/lib -Wl,-Map=\$@.map" >"$W/wpa.log" 2>&1 || { tail -30 "$W/wpa.log"; exit 1; }

echo "== libnl 3.7 + iw 5.19"
if [ "$(cat "$P/.libnl" 2>/dev/null)" != "libnl-3.7.0 $A7" ]; then
    rm -rf "$W/libnl-3.7.0" && tar xzf "$DL/src/libnl-3.7.0.tar.gz" -C "$W"
    ( cd "$W/libnl-3.7.0" && ./configure --host=arm-linux-musleabihf --prefix="$P" --enable-static \
          --disable-shared --disable-cli --disable-debug CC="$CC" && make -j"$(nproc)" && make install ) >"$W/libnl.log" 2>&1 \
        || { tail -30 "$W/libnl.log"; exit 1; }
    echo "libnl-3.7.0 $A7" >"$P/.libnl"
fi
rm -rf "$W/iw-5.19" && tar xJf "$DL/src/iw-5.19.tar.xz" -C "$W"
PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" PKG_CONFIG_PATH='' make -C "$W/iw-5.19" -j"$(nproc)" CC="$CC" \
    LDFLAGS="-static -Wl,-Map=\$@.map" >"$W/iw.log" 2>&1 || { tail -30 "$W/iw.log"; exit 1; }

echo "== wifiscan"
$CC -static -O2 -Wall -Wextra -Wl,-Map="$W/wifiscan.map" -o "$W/wifiscan" "$SRC/tools/wifiscan.c"

BINS="$WPA/wpa_supplicant/wpa_supplicant $WPA/wpa_supplicant/wpa_cli $W/iw-5.19/iw $W/wifiscan"
echo "== CPU check"
# Every object ARMv7-A Thumb-2, compiled C also VFPv4, NEON-FMA and DIV
OBJS="$P/lib/libcrypto.a $P/lib/libssl.a $T/libnl-tiny.a $P/lib/libnl-3.a $P/lib/libnl-genl-3.a
      $(find "$WPA" "$W/iw-5.19" -name '*.o' | sort | tr '\n' ' ')"
nmembers() { local a n=0; for a in "$@"; do
    if [ "${a%.a}" != "$a" ]; then n=$((n + $(arm-linux-musleabihf-ar t "$a" | grep -c '\.o$'))); else n=$((n + 1)); fi
done; echo "$n"; }
arm-linux-musleabihf-readelf -A -p .comment $OBJS >"$W/a7-attributes.txt" 2>/dev/null || true
awk -v want="$(nmembers $OBJS)" '
    function done_() {
        if (f == "") return
        n++; if (c) nc++; else asmtags[fp "/" simd "/" div]++
        if (!(v && t)) bad = bad "  " f ": not ARMv7-A with Thumb-2\n"
        else if (c && !(fp == "VFPv4" && simd == "NEONv1 with Fused-MAC" && div == "v7-A")) bad = bad "  " f ": C without VFPv4/NEON-FMA/DIV\n"
    }
    /^File: / { done_(); f = $2; v = t = c = 0; fp = simd = div = "-" }
    /Tag_CPU_arch: v7$/ { v = 1 }
    /Tag_THUMB_ISA_use: Thumb-2/ { t = 1 }
    /Tag_FP_arch: / { fp = $2 }
    /Tag_Advanced_SIMD_arch: / { sub(/.*Tag_Advanced_SIMD_arch: /, ""); simd = $0 }
    /Tag_DIV_use: Allowed in v7-A/ { div = "v7-A" }
    /GCC: \(GNU\)/ { c = 1 }
    END {
        done_()
        if (n != want) bad = bad "  readelf saw " n " objects of " want "\n"
        if (bad != "") { printf "not built for the Cortex-A7:\n%s", bad > "/dev/stderr"; exit 1 }
        printf "   %d objects (OpenSSL, libnl-tiny, libnl, wpa_supplicant, iw), all ARMv7-A Thumb-2\n", n
        printf "   %d compiled C: VFPv4, NEON with FMA, hardware divide\n", nc
        for (k in asmtags) printf "   %d assembler (FP/SIMD/DIV %s)\n", asmtags[k], k
    }' "$W/a7-attributes.txt"
for b in $BINS; do
    m="$b.map"; n="$(basename "$b")"
    # libc and crt*.o only from the Cortex-A7 sysroot, never the toolchain's own lib/
    awk -v sys="$SYS/lib/" '
        $1 == "LOAD" && $2 ~ /\/(libc\.a|[A-Za-z]*crt1\.o|crt[in]\.o)$/ { if (index($2, sys) == 1) ok++; else bad++ }
        END { exit !(ok >= 2 && bad == 0) }' "$m" || { echo "$n: not linked against $SYS" >&2; exit 1; }
    [[ "$(arm-linux-musleabihf-readelf -A "$b")" == *"Tag_CPU_arch: v7"* ]] || { echo "$n: not ARMv7" >&2; exit 1; }
    echo "   $n: libc from $SYS; ARMv5TE from libgcc: $(grep -oE '^[^ ]*/libgcc(_eh)?\.a\([^)]*\)' "$m" \
        | sed 's/.*(\(.*\))/\1/' | sort -u | tr '\n' ' ')"
done

for b in $BINS; do
    arm-linux-musleabihf-strip -o "$OUT/$(basename "$b")" "$b"
done
( cd "$OUT" && sha256sum wpa_supplicant wpa_cli iw wifiscan | tee SHA256SUMS-userland.txt )
