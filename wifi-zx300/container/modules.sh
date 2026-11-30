#!/usr/bin/env bash
# modules.sh — runs inside the build container (see ../build.sh). Makes the four Wi-Fi modules from
# Sony's NW-ZX300 kernel tree:
#
#   backports-3.17.1-1/                 compat.ko, cfg80211.ko, and MediaTek's CONSYS Wi-Fi driver
#                                       (wlan_mt.ko), which knows the MT8590 by chip id
#   drivers/misc/mediatek/conn_soc/common/linux/pub/wmt_chrdev_wifi.c
#                                       mtk_wmt_wifi_soc.ko: /dev/wmtWifi, power on/off through WMT
#
# All of it is in Sony's tree and switched off in the ZX300's kernel. The same recipe as Cinder's
# wifi/build.sh for the NW-A50 (same SoC, same kernel version); ../patches/ holds the only changes.
set -euo pipefail
SRC=/src DL=/dl OUT=/out W=/work
K="$W/kernel"
MK=(ARCH=arm CROSS_COMPILE=arm-linux-gnueabihf-)

echo "== GCC 4.9.3 for ARM"
TC="$W/tc"
if [ ! -x "$TC/usr/bin/arm-linux-gnueabihf-gcc-4.9" ]; then
    rm -rf "$TC" && mkdir -p "$TC"
    for d in "$DL"/debs/*.deb; do dpkg-deb -x "$d" "$TC"; done
fi
mkdir -p "$W/bin"
# The packaged driver looks for its assembler where Ubuntu put it; point it at the container's ARM
# binutils and at the two old libraries (isl 0.16, mpfr 3) it was linked against.
cat >"$W/bin/arm-linux-gnueabihf-gcc" <<EOF
#!/bin/sh
LD_LIBRARY_PATH=$TC/usr/lib/x86_64-linux-gnu exec $TC/usr/bin/arm-linux-gnueabihf-gcc-4.9 -B/usr/arm-linux-gnueabihf/bin/ "\$@"
EOF
chmod +x "$W/bin/arm-linux-gnueabihf-gcc"
for t in ld as ar nm objcopy objdump strip readelf; do ln -sf "/usr/bin/arm-linux-gnueabihf-$t" "$W/bin/arm-linux-gnueabihf-$t"; done
export PATH="$W/bin:$PATH"
arm-linux-gnueabihf-gcc --version | head -1

echo "== Sony's NW-ZX300 kernel tree, configured as the player's own kernel"
# The modules are only safe to load if the tree is configured like the running kernel: a different
# option can move a field in a structure the modules share with it. So the tree is configured from
# the ZX300's own /proc/config.gz (device/zx300-proc-config.txt, read over ADB on 2026-11-28), not
# from Sony's BBDMP3_linux_debug_defconfig: that defconfig is the same apart from CONFIG_MMC_FFU
# (eMMC field firmware update), which the shipped kernel has on and the defconfig off.
CFG="$SRC/device/zx300-proc-config.txt"
CFGSUM="$(sha256sum "$CFG" | cut -d' ' -f1)"
if [ ! -f "$K/.prepared" ] || [ "$(cat "$K/.prepared")" != "$CFGSUM" ]; then
    if [ ! -f "$K/Makefile" ]; then
        rm -rf "$K" && mkdir -p "$K"
        tar xzf "$DL/kernel/linux-kernel-3.10.26.tar.gz" -C "$K"
    fi
    cp "$CFG" "$K/.config"
    make -C "$K" "${MK[@]}" olddefconfig >/dev/null
    make -C "$K" "${MK[@]}" prepare >"$W/prepare.log" 2>&1 || { tail -30 "$W/prepare.log"; exit 1; }
    make -C "$K" "${MK[@]}" scripts >>"$W/prepare.log" 2>&1 || { tail -30 "$W/prepare.log"; exit 1; }
    echo "$CFGSUM" >"$K/.prepared"
fi

# Check the result option by option. The only differences allowed are options the player's kernel
# was built with that Sony's source release has no Kconfig entry for (drivers left out of the
# release, such as the NFC chip's); every option the tree knows must match the player exactly.
norm() { sed -n 's/^# \(CONFIG_[A-Za-z0-9_]*\) is not set$/\1=n/; /^CONFIG_/p' "$1" | sort; }
diff <(norm "$CFG") <(norm "$K/.config") >"$OUT/config-diff.txt" || true
bad=0; : >"$OUT/config-not-in-release.txt"
while read -r line; do
    sym="${line#[<>] }"; sym="${sym%%=*}"
    if [ "${line:0:1}" = "<" ] && ! grep -q "^\(# \)\?$sym[= ]" "$K/.config"; then
        echo "${line#< }" >>"$OUT/config-not-in-release.txt"
    else
        echo "config mismatch: $line" >&2; bad=1
    fi
done < <(grep '^[<>] ' "$OUT/config-diff.txt")
[ $bad = 0 ] || { echo "the tree is not configured like the player's kernel (out/config-diff.txt)" >&2; exit 1; }
echo "kernel config: every option the tree knows matches the ZX300's /proc/config.gz;" \
     "$(wc -l <"$OUT/config-not-in-release.txt") of the player's options have no Kconfig entry in the release" \
     "($(grep -c '=[ym]$' "$OUT/config-not-in-release.txt" || true) of them on; out/config-not-in-release.txt)"

echo "== backports + MediaTek wlan"
BP="$W/backports"
rm -rf "$BP"   # a fixed path inside the build volume, remade from the tree every run
cp -a "$K/backports-3.17.1-1" "$BP"
for p in "$SRC"/patches/*.patch; do echo "applying $(basename "$p")"; patch -s -p1 -d "$BP" < "$p"; done
# The wlan directory is gated on the KERNEL's config (CONFIG_, not backports' CPTCFG_), which Sony
# left off; say it is on for this build only.
make -C "$BP" KLIB="$K" KLIB_BUILD="$K" "${MK[@]}" \
    CONFIG_MTK_CONNSYS_WIFI=m CONFIG_MTK_WLAN_SUPPORT=y CONFIG_MTK_WLAN_CHIP=CONSYS -j"$(nproc)" >"$W/backports.log" 2>&1 \
    || { tail -40 "$W/backports.log"; exit 1; }

echo "== mtk_wmt_wifi_soc"
C="$K/drivers/misc/mediatek/conn_soc"
M="$W/wmtwifi"; rm -rf "$M"; mkdir -p "$M"
cp "$C/common/linux/pub/wmt_chrdev_wifi.c" "$M/"
cat >"$M/Makefile" <<EOF
obj-m := mtk_wmt_wifi_soc.o
mtk_wmt_wifi_soc-objs := wmt_chrdev_wifi.o
ccflags-y += -I$C/common/linux/include -I$C/common/linux/pri/include -I$C/common/core/include
ccflags-y += -I$C/common/include -I$C/common/linux -I$C/common -I$C/../common_detect -I$C/include
# The running kernel's WMT module exports the ABSTRACT WMT API (functions take a chip type); without
# this the header declares the one-argument forms and the calls pass garbage for it.
ccflags-y += -DWMT_CREATE_NODE_DYNAMIC=1 -DMTK_WCN_WMT_STP_EXP_SYMBOL_ABSTRACT
EOF
make -C "$K" "${MK[@]}" M="$M" modules >"$W/wmtwifi.log" 2>&1 || { tail -30 "$W/wmtwifi.log"; exit 1; }

echo "== out/"
for ko in "$BP/compat/compat.ko" "$BP/net/wireless/cfg80211.ko" "$M/mtk_wmt_wifi_soc.ko" \
          "$BP/drivers/net/wireless/mt_soc/conn_soc/mt_wifi/wlan/wlan_mt.ko"; do
    o="$OUT/$(basename "$ko")"
    arm-linux-gnueabihf-strip --strip-debug -o "$o" "$ko"
    vm="$(modinfo -F vermagic "$o")"
    case "$vm" in "3.10.26 SMP preempt mod_unload ARMv7"*) ;; *) echo "wrong vermagic: $vm" >&2; exit 1 ;; esac
    # What each module needs from the kernel or the modules before it, for checking on the player
    # against /proc/kallsyms before anything is loaded.
    arm-linux-gnueabihf-nm -u "$o" | awk '{print $2}' | sort >"$OUT/$(basename "$ko" .ko).undef"
    arm-linux-gnueabihf-nm "$o" | sed -n 's/.* __ksymtab_\(.*\)$/\1/p' | sort >"$OUT/$(basename "$ko" .ko).exports"
done
( cd "$OUT" && sha256sum compat.ko cfg80211.ko mtk_wmt_wifi_soc.ko wlan_mt.ko | tee SHA256SUMS-modules.txt )
