#!/bin/sh
# wifid host tests (wifi_conf.h text handling and roaming choice)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zx300-wifid.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
CC="${CC:-cc}"
FLAGS="-std=gnu11 -O1 -g -Wall -Wextra -Werror -I$SRC/targets/nw-zx300/native"
# Build with sanitizers, otherwise plain
if "$CC" $FLAGS -fsanitize="${SAN:-undefined}" -fno-sanitize-recover=all -o "$WORK/t" "$HERE/test-wifi-conf.c" 2>/dev/null; then
    :
else
    "$CC" $FLAGS -o "$WORK/t" "$HERE/test-wifi-conf.c"
fi
"$WORK/t" "$SRC/targets/nw-zx300/ui/wifi/WifiText.js"
