#!/usr/bin/env bash
# push-network.sh [DIR] — put one WPA2 network on the player for a test, typed by you.
#
# Asks for the network name and password on this computer (the password is not echoed), turns the
# password into the 256-bit key wpa_supplicant uses (PBKDF2-SHA1, as wpa_passphrase does), and
# writes DIR/wpa.conf on the player (default /tmp/wifi; mode 600, owner root) over ADB. Only the
# derived key goes to the player, never the password itself, and nothing is saved on this computer.
# /tmp on the player is cleared at the next restart.
set -euo pipefail
DIR="${1:-/tmp/wifi}"
read -r -p "Network name (SSID): " SSID
read -r -s -p "Password: " PASS; echo
[ -n "$SSID" ] && [ ${#PASS} -ge 8 ] && [ ${#PASS} -le 63 ] || { echo "need a name and an 8-63 character password" >&2; exit 1; }
PSK="$(SSID="$SSID" PASS="$PASS" python3 -I -c '
import hashlib, os
print(hashlib.pbkdf2_hmac("sha1", os.environ["PASS"].encode(), os.environ["SSID"].encode(), 4096, 32).hex())')"
unset PASS
SSIDHEX="$(printf '%s' "$SSID" | xxd -p | tr -d '\n')"
conf="ctrl_interface=/tmp/zx300-wifi/ctrl
update_config=0
network={
	ssid=$SSIDHEX
	psk=$PSK
	key_mgmt=WPA-PSK
}"
# Through a private temporary file (the player's adbd does not pass stdin to a shell command); it
# holds the derived key, not the password, and is deleted on exit.
umask 077
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
printf '%s\n' "$conf" >"$tmp"
adb shell "mkdir -p '$DIR'" && adb push "$tmp" "$DIR/wpa.conf" >/dev/null \
    && adb shell "chmod 600 '$DIR/wpa.conf' && echo 'written: $DIR/wpa.conf'"
