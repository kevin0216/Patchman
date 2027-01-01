#!/bin/sh
# Host test of tools/nextman.sh with a stand-in adb (no Walkman needed)
set -eu
HERE="$(cd "$(dirname "$0")/.." && pwd)"
SH=${TEST_SH:-sh}
W="$(mktemp -d "${TMPDIR:-/tmp}/nextman-sh.XXXXXX")"
trap 'rm -rf "${W:?}"' EXIT
N=0
ok() { N=$((N + 1)); echo "ok - $*"; }
die() { echo "not ok - $*"; cat "$W/out" 2>/dev/null; exit 1; }
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }

# ================================================================================================= #
#   Stand-ins

mkdir -p "$W/bin" "$W/pkg dir/Install/Data/Device" "$W/pkg dir/Remove/Data/Device"
P="$W/pkg dir"
cp "$HERE/tools/nextman.sh" "$P/"
echo install > "$P/Install/Data/Device/NW_WM_FW.UPG"
echo remove > "$P/Remove/Data/Device/NW_WM_FW.UPG"
printf '{\n  "version": "2026.01.02.0304",\n}\n' > "$P/manifest.json"
for f in Install Remove; do
    echo "$(sha "$P/$f/Data/Device/NW_WM_FW.UPG")  $f/Data/Device/NW_WM_FW.UPG"
done > "$P/SHA256SUMS.txt"

# adb with its state in $FAKE (shell always exits 0, CRLF output, like the Walkman)
cat > "$W/bin/adb" <<'ADB'
#!/bin/sh
D=$FAKE
[ "$1" = start-server ] && exit 0
if [ "$1" = devices ]; then printf 'List of devices attached\r\nPHONE\tdevice\r\n'; [ -f "$D/gone" ] || printf 'ZX\tdevice\r\n'; exit 0; fi
[ "$1" = -s ] || exit 1
S=$2; shift 2
echo "$S $*" >> "$D/calls"
[ "$S" = ZX ] || exit 0
if [ "$1" = push ]; then cp "$2" "$D/part"; [ ! -f "$D/corrupt" ] || echo x >> "$D/part"; exit 0; fi
say() { printf '%s\r\n' "$1"; }
case "$2" in
    *StockRevert*) say zx300 ;;
    *"id -u"*) say 0 ;;
    *"grep ' /contents"*) [ -f "$D/msc" ] || [ -f "$D/msc-after" -a -f "$D/rebooted" ] || say "/emmc@contents /contents vfat rw,noexec 0 0" ;;
    "nvpstr ufn") say NW_WM_FW ;;
    *capacity*) cat "$D/battery" ;;
    *"df -Pk"*) say 9999999 ;;
    *version.txt*) [ ! -f "$D/version" ] || cat "$D/version" ;;
    *"wc -l"*) [ ! -f "$D/log" ] || say "$(wc -l < "$D/log")" ;;
    *boot_id*) cat "$D/boot" ;;
    *sha256sum*) say "$(shasum -a 256 "$D/part" 2>/dev/null || sha256sum "$D/part")" ;;
    *"mv -f"*) mv "$D/part" "$D/upg"; say moved ;;
    *"fup 0x70555766"*) [ -f "$D/noflag" ] || echo 0x70555766 > "$D/flag" ;;
    *"fup 0xFFFFFFFF"*) echo -1 > "$D/flag"; rm -f "$D/upg" "$D/part" ;;
    "nvpflag fup") cat "$D/flag" ;;
    reboot)
        echo -1 > "$D/flag"
        [ -f "$D/stuck" ] || echo boot-2 > "$D/boot"
        cat "$D/result" >> "$D/log"; touch "$D/rebooted"
        # USB Mass Storage after the restart: the computer mounts the storage
        if [ -f "$D/msc-after" ]; then mkdir -p "$D/vol/CFW"; : > "$D/vol/CFW/settings.txt"; cp "$D/log" "$D/vol/Patchman-install.log"; cp "$D/upg" "$D/vol/NW_WM_FW.UPG"; fi ;;
    *"tail -n +"*) n=${2#*+}; tail -n "+${n%% *}" "$D/log" ;;
    *"rm -f"*) rm -f "$D/upg" ;;
esac
exit 0
ADB
chmod 755 "$W/bin/adb"
export PATH="$W/bin:$PATH" NEXTMAN_POLL=0 NEXTMAN_WAIT=2
unset ANDROID_SERIAL || :
# New Walkman state for each run
reset() {
    FAKE="$(mktemp -d "$W/walkman.XXXXXX")"
    export FAKE
    echo 80 > "$FAKE/battery"; echo boot-1 > "$FAKE/boot"; echo -1 > "$FAKE/flag"
    echo "SUCCESS: an earlier run" > "$FAKE/log"
    echo "SUCCESS: done" > "$FAKE/result"
    : > "$FAKE/calls"
}
run() { "$SH" "$P/nextman.sh" "$@" </dev/null > "$W/out" 2>&1; }
refused() { if run "$@"; then die "passed: $*"; fi; }
has() { grep -q -- "$1" "$W/out" || die "no '$1'"; }
never() { if grep -q -E "$1" "$FAKE/calls"; then die "the Walkman got: $1"; fi; }
CHANGES='push|0x70555766|reboot'

# ================================================================================================= #
#   Runs

reset; run install -y || die "install"
has "SUCCESS: done"; has "2026.01.02.0304"
if grep -q "earlier run" "$W/out"; then die "an old log line was shown"; fi
never '^PHONE .*(push|reboot|nvpflag)'
[ ! -f "$FAKE/upg" ] || die "update file left"
ok "install finds the Walkman next to a phone, and tidies up"

reset; touch "$FAKE/msc-after"
NEXTMAN_MOUNTS="$FAKE/vol" run install -y || die "install into USB Mass Storage"
has "SUCCESS: done"; [ ! -f "$FAKE/vol/NW_WM_FW.UPG" ] || die "update file left on the mounted storage"
ok "reads the result from the storage the computer mounted"

reset; echo Nextman > "$FAKE/version"; run uninstall -y || die "uninstall"; has "SUCCESS: done"
ok "uninstall"

reset; refused uninstall -y; has "not installed"; never "$CHANGES"
ok "uninstall refuses when nothing is installed"

reset; run install -n || die "check"; has "nothing changed"; never "$CHANGES"
ok "-n changes nothing"

reset; refused install; has "use -y"; never "$CHANGES"
ok "asks first"

reset; echo "ERROR: no space" > "$FAKE/result"; refused install -y; has "ERROR: no space"
ok "a failed update is not hidden by an old SUCCESS line"

reset; touch "$FAKE/stuck"; refused install -y; has "no result"
ok "no restart times out"

reset; touch "$FAKE/corrupt"; refused install -y; has "damaged"; never reboot
[ ! -f "$FAKE/part" ] || die "bad copy left"
ok "a damaged copy stops before the update flag"

reset; touch "$FAKE/noflag"; refused install -y; has "update flag"; never reboot
[ ! -f "$FAKE/upg" ] || die "update file left"
ok "an update flag that does not take stops before the restart"

reset; echo 12 > "$FAKE/battery"; refused install -y; has "12%"; never "$CHANGES"
reset; touch "$FAKE/msc"; refused install -y; has "Mass Storage"; never "$CHANGES"
reset; touch "$FAKE/gone"; refused install -y; has "no NW-ZX300"
ok "low battery, USB Mass Storage and no Walkman are refused"

reset; echo x >> "$P/Install/Data/Device/NW_WM_FW.UPG"; refused install -y; has "damaged"; never "$CHANGES"
ok "a damaged package is refused"
echo "PASS $N nextman.sh checks"
