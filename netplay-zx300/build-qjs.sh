#!/usr/bin/env bash
# Static musl qjs build for netplayd's player-code solver
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${ZX300_NETPLAY_WORK:-/Volumes/Data/patchman-zx300-work/ytmusic}"
export ZX300_NETPLAY_WORK="$WORK" MUSL_TOOLS_OUT="${MUSL_TOOLS_OUT:-$WORK/qjs-a7}"
case "${1:-}" in ''|verify) ;; *) echo "usage: $0 [verify]" >&2; exit 2 ;; esac
mkdir -p "$WORK/out"
"$HERE/../source/targets/nw-zx300/native/build-musl-tools.sh" ${1:+"$1"} qjs
cp "$MUSL_TOOLS_OUT/qjs" "$WORK/out/qjs"
( cd "$WORK/out" && shasum -a 256 qjs | tee SHA256SUMS-qjs.txt )
