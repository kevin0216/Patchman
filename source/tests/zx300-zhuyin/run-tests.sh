#!/bin/sh
# Zhuyin phrase host test (zhuyin_phrases.h on the shipped table)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zx300-zhuyin.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
CXX="${CXX:-c++}"
FLAGS="-std=c++17 -O1 -g -Wall -Wextra -Werror -I$SRC/targets/nw-zx300/native"
# Build with sanitizers, otherwise plain
if "$CXX" $FLAGS -fsanitize="${SAN:-undefined}" -fno-sanitize-recover=all -o "$WORK/t" "$HERE/test-phrases.cpp" 2>/dev/null; then
    :
else
    "$CXX" $FLAGS -o "$WORK/t" "$HERE/test-phrases.cpp"
fi
"$WORK/t" "$SRC/targets/nw-zx300/bin/zhuyin-phrases.bin"
