#!/usr/bin/env bash
# userland.sh — runs inside the build container (see ../build.sh). The programs the player needs
# beside the modules, static against musl so they do not depend on the ZX300's glibc:
#
#   out/wpa_supplicant, out/wpa_cli   join a network (WPA2, WPA3/SAE, OWE, WPA2 enterprise)
#   out/iw                            inspect the radio, set power save
#   out/wifiscan                      a scan with no libraries (tools/wifiscan.c), for bring-up
#
# The same configuration as Cinder's wifi/build-userland.sh, cut to the Wi-Fi programs.
set -euo pipefail
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-1735689600}"   # no build date in the output
SRC=/src DL=/dl OUT=/out
W=/work/userland; P="$W/prefix"
mkdir -p "$W" "$P"

MUSL="$W/arm-linux-musleabihf-cross"
[ -x "$MUSL/bin/arm-linux-musleabihf-gcc" ] || tar xzf "$DL/musl/arm-linux-musleabihf-cross.tgz" -C "$W"
export PATH="$MUSL/bin:$PATH"
CC=arm-linux-musleabihf-gcc

OSSL=openssl-3.5.9; WPAV=wpa_supplicant-2.12
echo "== $OSSL"
if [ "$(cat "$P/.openssl" 2>/dev/null)" != "$OSSL" ]; then
    rm -rf "$P" "$W/$OSSL" && mkdir -p "$P"
    tar xzf "$DL/src/$OSSL.tar.gz" -C "$W"
    ( cd "$W/$OSSL" && ./Configure linux-armv4 no-shared no-tests no-engine no-dso -static \
          --prefix="$P" --cross-compile-prefix=arm-linux-musleabihf- && make -j"$(nproc)" && make install_sw ) >"$W/openssl.log" 2>&1 \
        || { tail -30 "$W/openssl.log"; exit 1; }
    [ -d "$P/lib32" ] && [ ! -e "$P/lib" ] && ln -s lib32 "$P/lib"
    echo "$OSSL" >"$P/.openssl"
fi

echo "== libnl-tiny (for wpa_supplicant)"
T="$W/libnl-tiny"
rm -rf "$T" && cp -a "$DL/src/libnl-tiny" "$T"
( cd "$T" && mkdir -p obj && for f in attr cache cache_mngt error genl genl_ctrl genl_family genl_mngt handlers msg nl object socket unl; do
      $CC -Os -Iinclude -c "$f.c" -o "obj/$f.o"; done && arm-linux-musleabihf-ar rcs libnl-tiny.a obj/*.o ) >"$W/libnl-tiny.log" 2>&1 \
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
make -C "$WPA/wpa_supplicant" -j"$(nproc)" CC=$CC EXTRA_CFLAGS="-I$T/include -I$P/include -D_GNU_SOURCE" \
    LDFLAGS="-static -L$T -L$P/lib" >"$W/wpa.log" 2>&1 || { tail -30 "$W/wpa.log"; exit 1; }

echo "== libnl 3.7 + iw 5.19"
if [ ! -f "$P/lib/libnl-genl-3.a" ]; then
    rm -rf "$W/libnl-3.7.0" && tar xzf "$DL/src/libnl-3.7.0.tar.gz" -C "$W"
    ( cd "$W/libnl-3.7.0" && ./configure --host=arm-linux-musleabihf --prefix="$P" --enable-static \
          --disable-shared --disable-cli --disable-debug && make -j"$(nproc)" && make install ) >"$W/libnl.log" 2>&1 \
        || { tail -30 "$W/libnl.log"; exit 1; }
fi
rm -rf "$W/iw-5.19" && tar xJf "$DL/src/iw-5.19.tar.xz" -C "$W"
PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" PKG_CONFIG_PATH='' make -C "$W/iw-5.19" -j"$(nproc)" CC=$CC LDFLAGS=-static >"$W/iw.log" 2>&1 \
    || { tail -30 "$W/iw.log"; exit 1; }

echo "== wifiscan"
$CC -static -Os -Wall -Wextra -o "$W/wifiscan" "$SRC/tools/wifiscan.c"

for b in "$WPA/wpa_supplicant/wpa_supplicant" "$WPA/wpa_supplicant/wpa_cli" "$W/iw-5.19/iw" "$W/wifiscan"; do
    arm-linux-musleabihf-strip -o "$OUT/$(basename "$b")" "$b"
done
( cd "$OUT" && sha256sum wpa_supplicant wpa_cli iw wifiscan | tee SHA256SUMS-userland.txt )
