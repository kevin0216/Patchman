#!/bin/sh
# run-tests.sh — host tests for wifid's pure text work (r42: scan-flag security, join refusals, the
# saved-network block, the SAE clean-up, the debug log's event filter; r43: which access point to roam
# to). Needs a C compiler; uses UBSan when the compiler has it (SAN=address,undefined adds
# AddressSanitizer: on the macOS 27 Mac this was written on, an ASan program hangs at start-up, even
# an empty one). No device, no Docker.
#
#   sh source/tests/zx300-wifid/run-tests.sh
#
# wifid itself (Linux-only: inotify, klogctl, finit_module) is checked under qemu by
# tests/zx300-musl-tools/test-musl-tools.sh (SECTIONS=wifid), and its roaming against a simulated
# wpa_supplicant by run-roam-sim.sh beside this file (Docker, about two minutes).
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zx300-wifid.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
CC="${CC:-cc}"
FLAGS="-std=gnu11 -O1 -g -Wall -Wextra -Werror -I$SRC/targets/nw-zx300/native"
if "$CC" $FLAGS -fsanitize="${SAN:-undefined}" -fno-sanitize-recover=all -o "$WORK/t" "$HERE/test-wifi-conf.c" 2>/dev/null; then
    :
else
    "$CC" $FLAGS -o "$WORK/t" "$HERE/test-wifi-conf.c"
fi
"$WORK/t" "$SRC/targets/nw-zx300/ui/wifi/WifiText.js"
