#!/usr/bin/env bash
# push-network.sh [DIR]: put one WPA2 network on the player for a test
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
# Via a private temp file (player's adbd doesn't pass stdin)
umask 077
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
printf '%s\n' "$conf" >"$tmp"
adb shell "mkdir -p '$DIR'" && adb push "$tmp" "$DIR/wpa.conf" >/dev/null \
    && adb shell "chmod 600 '$DIR/wpa.conf' && echo 'written: $DIR/wpa.conf'"
