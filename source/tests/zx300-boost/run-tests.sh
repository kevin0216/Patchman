#!/bin/sh
# Host test for pmboost (targets/nw-zx300/native/pmboost.cpp): the CPU floor raised at a touch.
#
#   sh source/tests/zx300-boost/run-tests.sh
#
# Builds pmboost for this computer (-DPM_HOST: the paths are arguments, a FIFO stands in for the
# touch panel, plain files for cpufreq's) and plays touches into it (boost.py: the player's 16-byte
# input events, as the himax panel reports them), checking scaling_min_freq as it goes.
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../../targets/nw-zx300/native/pmboost.cpp"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pmboost-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
${CXX:-c++} -std=c++11 -O2 -Wall -Wextra -Wno-unused-parameter -Werror -DPM_HOST "$SRC" -o "$WORK/pmboost"
python3 -I -B "$HERE/boost.py" "$WORK/pmboost" "$WORK"
