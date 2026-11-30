# wifid-cases.sh — run under the device's busybox sh in the qemu container (see test-musl-tools.sh).
# $1 = wifid to test, $2 = output folder. /tmp, /data and /system/vendor/patchman/wifi are empty test
# folders; there is no wlan0, no /dev/wmtWifi and no CAP_SYS_MODULE, so "on" fails at the first module
# (finit_module refused) as it would with a broken driver. What this checks is wifid's own logic:
# command files, the saved-network file (wifi_conf.h), hex/JSON escaping, wifi.json, the log.
W=$1; O=$2
BB=/bin/busybox
UI=/tmp/patchman-wifi/ui
$BB mkdir -p "$O" /system/vendor/patchman/wifi /data/sony-peq     # /data/sony-peq exists on the player
for m in compat cfg80211 mtk_wmt_wifi_soc wlan_mt; do echo dummy >/system/vendor/patchman/wifi/$m.ko; done
snap() { # N: wait for wifid to take the command and settle, then copy its state
    i=0; while [ -n "$($BB ls $UI | $BB grep '^cmd\.' 2>/dev/null)" ] && [ $i -lt 100 ]; do $BB usleep 100000; i=$((i+1)); done
    $BB sleep 2
    $BB cp $UI/wifi.json "$O/$1.json" 2>/dev/null || echo "(no wifi.json)" >"$O/$1.json"
    if [ -f /data/sony-peq/wifi/wpa.conf ]; then $BB cp /data/sony-peq/wifi/wpa.conf "$O/$1.conf"; else echo "(no wpa.conf)" >"$O/$1.conf"; fi
    { $BB ls -ln /data/sony-peq/wifi $UI | $BB awk '{print $1, $3, $4, $NF}'; } >"$O/$1.ls" 2>&1
}
cmd() { # SLOT TEXT...: a command file the way the player writes it (whole file, then visible)
    slot=$1; shift
    printf "$@" >$UI/.c.tmp; $BB mv $UI/.c.tmp $UI/cmd.$slot
}
"$W" --once; echo "once exit=$?" >"$O/00-once.exit"
$BB cp $UI/wifi.json "$O/00-once.json"
"$W" 2>"$O/wifid.log" &
pid=$!
$BB sleep 3; snap 01-start
cmd 0 'join\n4d794e6574\ncorrect horse battery\n';            snap 02-join-psk
cmd 1 'join\n%s\n\n' 22205c0a4ed6f6727469e280a8e298852dff00ff  ; snap 03-join-open-odd-bytes
cmd 2 'join\n4f74686572\nshort\n';                             snap 04-join-short-pass
cmd 3 'join\n4f74686572\npass\001word\n';                      snap 05-join-control-char
cmd 4 'join\nzz\nwhatever1\n';                                 snap 06-join-bad-hex
cmd 5 'join\n4D794E6574\nanother password\n';                  snap 07-join-again-upper
cmd 6 'connect\n4d794e6574\n';                                 snap 08-connect-off
cmd 7 'forget\n22205c0a4ed6f6727469e280a8e298852dff00ff\n';    snap 09-forget
cmd 9 'bluetooth\n1\n';                                        snap 10-bluetooth
cmd 0 'scan\n';                                                snap 11-scan
cmd 1 'off\n';                                                 snap 12-off
cmd 2 'on\n';                                                  snap 13-on
# a command file owned by someone else than the player or root: deleted unread
printf 'forget\n4d794e6574\n' >$UI/.c.tmp; $BB chown 1234:1234 $UI/.c.tmp; $BB mv $UI/.c.tmp $UI/cmd.3; snap 14-cmd-wrong-owner
# names wifid does not take (cmd.x, cmd.10): left alone
printf 'forget\n4d794e6574\n' >$UI/.c.tmp; $BB mv $UI/.c.tmp $UI/cmd.x
printf 'forget\n4d794e6574\n' >$UI/.c.tmp; $BB mv $UI/.c.tmp $UI/cmd.10; $BB sleep 3
$BB ls $UI >"$O/15-ignored-names.ls"; $BB rm -f $UI/cmd.x $UI/cmd.10
cmd 4 'forget\n4d794e6574\n';                                  snap 16-forget-last
$BB kill $pid; wait $pid 2>/dev/null
# the log without its clock
$BB sed 's/^\[wifid [0-9]*\]/[wifid T]/' "$O/wifid.log" >"$O/wifid.log.notime"; $BB rm "$O/wifid.log"
