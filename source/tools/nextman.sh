#!/bin/sh
# Nextman Lite installer for macOS and Linux (adb)
set -eu
usage() {
    cat <<'TXT'
usage: sh nextman.sh install|uninstall [-n] [-y] [-s SERIAL] [PACKAGE]

  install      install or update Nextman Lite on the NW-ZX300 (over Nextman too)
  uninstall    remove Nextman Lite (or Nextman) and restore Walkman One
  -n           only check, change nothing
  -y           do not ask before starting
  -s SERIAL    use this adb device
  PACKAGE      unpacked Nextman Lite folder (default: the folder of this script)

Needs adb (Android platform-tools), ADB=1 in CFW/settings.txt and USB Mass Storage off.
TXT
}
die() { echo "ERROR: $*" >&2; exit 1; }

###########
# Options #
###########
[ $# -ge 1 ] || { usage >&2; exit 2; }
case "$1" in
    install) FOLDER=Install LOG=/contents/Patchman-install.log ;;
    uninstall|remove) FOLDER=Remove LOG=/contents/Patchman-remove.log ;;
    -h|--help|help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac
shift
CHECK_ONLY=0 YES=0 SERIAL=${ANDROID_SERIAL:-}
while getopts nys:h opt; do
    case "$opt" in
        n) CHECK_ONLY=1 ;;
        y) YES=1 ;;
        s) SERIAL=$OPTARG ;;
        h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[ $# -le 1 ] || { usage >&2; exit 2; }
PACKAGE=${1:-$(cd "$(dirname "$0")" && pwd)}

BB=/system/xbin/busybox
MARKER=/system/etc/.mod/stockrevert/StockRevert_Walkman_One_ZX300.exe
WAIT=${NEXTMAN_WAIT:-900} # seconds
POLL=${NEXTMAN_POLL:-5}   # seconds
STAGED=0

###########
# Helpers #
###########
sha256() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1
}
# The Walkman's adb shell always exits 0, so check the output only
walkman() { adb -s "$SERIAL" shell "$1" </dev/null 2>/dev/null | tr -d '\r'; }
number() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; }
# Walkman storage mounted on this computer (USB Mass Storage on)
mounted_log() {
    for d in ${NEXTMAN_MOUNTS:-/Volumes/* /media/*/* /run/media/*/* /media/*}; do
        [ -f "$d/CFW/settings.txt" ] && [ -f "$d/$(basename "$LOG")" ] && { echo "$d/$(basename "$LOG")"; return 0; }
    done 2>/dev/null
    return 1
}
cleanup() {
    [ "$STAGED" = 1 ] || return 0
    STAGED=0
    walkman "nvpflag fup 0xFFFFFFFF; $BB rm -f /contents/$UFN.UPG /contents/$UFN.UPG.part; sync" >/dev/null || :
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

###########
# Package #
###########
REL=$FOLDER/Data/Device/NW_WM_FW.UPG
UPG=$PACKAGE/$REL
[ -f "$UPG" ] && [ -f "$PACKAGE/SHA256SUMS.txt" ] || die "no Nextman Lite package in $PACKAGE (unzip NextmanLite_NW-ZX300.zip first)"
SUM=$(awk -v f="$REL" '$2 == f { print $1 }' "$PACKAGE/SHA256SUMS.txt")
[ -n "$SUM" ] && [ "$(sha256 "$UPG")" = "$SUM" ] || die "$REL is damaged, unzip the package again"
VERSION=$(sed -n 's/^  "version": "\(.*\)",$/\1/p' "$PACKAGE/manifest.json" 2>/dev/null || :)
echo "Package: Nextman Lite ${VERSION:-(unknown version)}"

###########
# Walkman #
###########
command -v adb >/dev/null 2>&1 || die "adb not found, install Android platform-tools (macOS: brew install --cask android-platform-tools)"
adb start-server >/dev/null 2>&1 || die "adb does not start"
if [ -z "$SERIAL" ]; then
    # Other adb devices (a phone) are left alone
    FOUND=
    for s in $(adb devices </dev/null | tr -d '\r' | awk '$2 == "device" { print $1 }'); do
        SERIAL=$s
        [ "$(walkman "[ -f $MARKER ] && echo zx300")" = zx300 ] && FOUND="$FOUND $s"
    done
    set -- $FOUND
    [ $# -gt 0 ] || die "no NW-ZX300 with Walkman One found (ADB=1 in CFW/settings.txt, USB Mass Storage off, then reconnect)"
    [ $# -eq 1 ] || die "more than one NW-ZX300, choose with -s:$FOUND"
    SERIAL=$1
fi
[ "$(walkman "[ -f $MARKER ] && echo zx300")" = zx300 ] || die "$SERIAL is not an NW-ZX300 with Walkman One"
[ "$(walkman "[ -x $BB ] && $BB id -u")" = 0 ] || die "no root shell or busybox on the Walkman"
[ -n "$(walkman "$BB grep ' /contents [^ ]* rw' /proc/mounts")" ] || die "internal storage is not available, turn USB Mass Storage off"

UFN=$(walkman "nvpstr ufn")
case "$UFN" in ''|*[!A-Za-z0-9_-]*) die "unexpected update file name: '$UFN'" ;; esac
BATTERY=$(walkman "$BB cat /sys/class/power_supply/battery/capacity")
number "$BATTERY" || die "battery level unknown"
[ "$BATTERY" -ge 30 ] || die "battery is at $BATTERY%, charge to 30% first"
FREE=$(walkman "$BB df -Pk /contents | $BB awk 'NR > 1 { print \$(NF-2) }'") # KiB
number "$FREE" || die "free space unknown"
NEED=$(($(wc -c < "$UPG") / 1024 + 32768))
[ "$FREE" -ge "$NEED" ] || die "internal storage needs $((NEED / 1024)) MB free"
INSTALLED=$(walkman "$BB head -n 1 /system/vendor/patchman/version.txt 2>/dev/null")
echo "Walkman: $SERIAL, battery $BATTERY%, installed: ${INSTALLED:-nothing}"
if [ "$FOLDER" = Remove ] && [ -z "$INSTALLED" ]; then die "Nextman is not installed"; fi
[ "$CHECK_ONLY" = 0 ] || { echo "Checks passed, nothing changed"; exit 0; }

if [ "$YES" = 0 ]; then
    [ -t 0 ] || die "nobody to ask, use -y"
    if [ "$FOLDER" = Install ]; then printf 'Install Nextman Lite now? '; else printf 'Remove Nextman Lite now? '; fi
    printf 'The Walkman restarts by itself. [y/N] '
    read -r answer || answer=
    case "$answer" in y|Y|yes|YES) ;; *) echo "Cancelled, nothing changed"; exit 0 ;; esac
fi

##########
# Update #
##########
# Log lines from earlier runs
OLD=$(walkman "[ -f $LOG ] && $BB wc -l < $LOG" | tr -d ' ')
number "$OLD" || OLD=0
BOOT=$(walkman "$BB cat /proc/sys/kernel/random/boot_id")
[ -n "$BOOT" ] || die "boot id unknown"

STAGED=1
echo "Copying the package"
adb -s "$SERIAL" push "$UPG" "/contents/$UFN.UPG.part" </dev/null >/dev/null 2>&1 || die "copy failed"
[ "$(walkman "$BB sha256sum /contents/$UFN.UPG.part" | cut -d' ' -f1)" = "$SUM" ] || die "the copy on the Walkman is damaged, try again"
[ "$(walkman "$BB mv -f /contents/$UFN.UPG.part /contents/$UFN.UPG && sync && echo moved")" = moved ] || die "could not place the update file"
walkman "nvpflag fup 0x70555766; sync" >/dev/null
case "$(walkman "nvpflag fup")" in ''|-1|0x[fF][fF][fF][fF][fF][fF][fF][fF]) die "could not set the update flag" ;; esac
# From here the updater clears the flag
STAGED=0
echo "Restarting into the updater (about a minute, keep the cable in)"
walkman reboot >/dev/null || :

##########
# Result #
##########
END=$(($(date +%s) + WAIT))
NEW= HOST=
while [ "$(date +%s)" -lt "$END" ]; do
    sleep "$POLL"
    NOW=$(walkman "$BB cat /proc/sys/kernel/random/boot_id" || :)
    case "$NOW" in ''|"$BOOT") continue ;; esac
    if [ -n "$(walkman "$BB grep ' /contents ' /proc/mounts" || :)" ]; then
        NEW=$(walkman "$BB tail -n +$((OLD + 1)) $LOG" || :)
    elif HOST=$(mounted_log); then
        # The Walkman restarted into USB Mass Storage
        NEW=$(tail -n +$((OLD + 1)) "$HOST" | tr -d '\r')
    else
        continue
    fi
    [ -n "$NEW" ] && break
done
if [ -z "$NEW" ]; then
    die "no result after the restart, read $(basename "$LOG") on the Walkman's internal storage"
fi
if ! printf '%s\n' "$NEW" | grep -q '^SUCCESS:'; then
    printf '%s\n' "$NEW" | tail -n 15 >&2
    die "the updater did not finish (log above)"
fi
if [ -n "$HOST" ]; then
    LEFT=$(dirname "$HOST")/$UFN.UPG
    if [ -f "$LEFT" ] && [ "$(sha256 "$LEFT")" = "$SUM" ]; then rm -f "$LEFT"; fi
else
    walkman "$BB rm -f /contents/$UFN.UPG" >/dev/null || :
fi
printf '%s\n' "$NEW" | grep '^SUCCESS:'
echo "Now disconnect USB, turn the Walkman fully off and on again"
[ "$FOLDER" = Remove ] || echo "Then play a PCM/FLAC song on wired headphones before the next restart (PEQ check)"
