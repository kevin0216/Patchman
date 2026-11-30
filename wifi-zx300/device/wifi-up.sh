#!/bin/sh
# wifi-up.sh [DIR] [CONF] [RUN] — bring Wi-Fi up on a Sony NW-ZX300, as root.
#
#   DIR    holds the four modules, wpa_supplicant, wpa_cli, iw and dhcp.sh   (default /tmp/wifi)
#   CONF   wpa_supplicant's network list                                     (default DIR/wpa.conf)
#   RUN    writable state: control socket, DHCP pid, DNS                    (default /tmp/zx300-wifi)
#
# Cinder's wifi/device/wifi-up.sh for the NW-A50, adapted: the ZX300 keeps busybox in /xbin and has
# no `busybox` on root's PATH. Loads compat, cfg80211, mtk_wmt_wifi_soc and wlan_mt (once per boot),
# powers the Wi-Fi function through WMT, gives the interface this player's own address, joins, and
# leaves udhcpc running for renewals. Exit 0 = associated and leased (or up with nothing saved);
# the last line says what failed otherwise.
D="${1:-/tmp/wifi}"
CONF="${2:-$D/wpa.conf}"
RUN="${3:-/tmp/zx300-wifi}"
BB="$(command -v busybox 2>/dev/null || echo /xbin/busybox)"
mkdir -p "$RUN" && chmod 700 "$RUN"
export WIFI_RUN="$RUN"   # dhcp.sh reads it
say() { echo "wifi-up: $*"; }

# The driver has no calibration file, so it would make up 00:08:22 plus three bytes of the boot
# clock — a new address on every power-on. Give it one derived from this player's eMMC CID instead:
# stable across boots, different per player, and locally administered (02:...).
cid="$(cat /sys/block/mmcblk0/device/cid 2>/dev/null)"
mac=""
[ -n "$cid" ] && mac="02:$(echo "$cid" | "$BB" md5sum | "$BB" cut -c1-10 | "$BB" sed 's/\(..\)/\1:/g; s/:$//')"
if ! grep -q '^wlan_mt ' /proc/modules; then
    for m in compat cfg80211 mtk_wmt_wifi_soc; do
        grep -q "^$m " /proc/modules || insmod "$D/$m.ko" || { say "insmod $m failed"; exit 1; }
    done
    insmod "$D/wlan_mt.ko" ${mac:+mac=$mac} || { say "insmod wlan_mt failed"; exit 1; }
fi
echo 1 > /dev/wmtWifi || { say "WMT would not power Wi-Fi"; exit 1; }
i=0; while [ ! -e /sys/class/net/wlan0 ] && [ $i -lt 20 ]; do sleep 1; i=$((i + 1)); done
[ -e /sys/class/net/wlan0 ] || { say "no wlan0 after 20 s"; exit 1; }

"$BB" ifconfig wlan0 up || { say "wlan0 would not come up"; exit 1; }

[ -f "$CONF" ] || { say "up: no network list at $CONF"; exit 0; }
"$D/wpa_cli" -p "$RUN/ctrl" -i wlan0 status >/dev/null 2>&1 \
    || "$D/wpa_supplicant" -B -D nl80211 -i wlan0 -c "$CONF" >/dev/null   # CONF names RUN/ctrl
grep -q 'network=' "$CONF" || { say "up: no saved network"; exit 0; }
# 60 s: on the NW-A50 a weak network once took 36.6 s from interface up to joined (Cinder's notes).
i=0; while [ $i -lt 60 ]; do
    "$D/wpa_cli" -p "$RUN/ctrl" -i wlan0 status 2>/dev/null | grep -q '^wpa_state=COMPLETED' && break
    sleep 1; i=$((i + 1))
done
[ $i -lt 60 ] || {
    "$BB" udhcpc -i wlan0 -b -p "$RUN/udhcpc.pid" -t 8 -s "$D/dhcp.sh" >/dev/null 2>&1
    say "did not join a network in 60 s"; exit 1
}

# 802.11 power save, as phones do; the driver starts with it off.
[ -x "$D/iw" ] && "$D/iw" dev wlan0 set power_save on 2>/dev/null

"$BB" udhcpc -i wlan0 -b -p "$RUN/udhcpc.pid" -t 8 -s "$D/dhcp.sh" >/dev/null 2>&1
i=0; while ! "$BB" ifconfig wlan0 | grep -q 'inet addr' && [ $i -lt 15 ]; do sleep 1; i=$((i + 1)); done
"$BB" ifconfig wlan0 | grep -q 'inet addr' || { say "joined, but no address from DHCP"; exit 1; }
say "up: $("$BB" ifconfig wlan0 | "$BB" sed -n 's/.*inet addr:\([0-9.]*\).*/\1/p') on $(cat /sys/class/net/wlan0/address)"
