#!/bin/sh
# pmboost host test (CPU floor raised on touch)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../../targets/nw-zx300/native/pmboost.cpp"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pmboost-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
${CXX:-c++} -std=c++11 -O2 -Wall -Wextra -Wno-unused-parameter -Werror -DPM_HOST "$SRC" -o "$WORK/pmboost"
python3 -I -B "$HERE/boost.py" "$WORK/pmboost" "$WORK"
