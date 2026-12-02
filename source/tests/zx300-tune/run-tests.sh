#!/bin/sh
# Host test for kernel-tune.sh (targets/nw-zx300/bin/kernel-tune.sh): the NW-ZX300's kernel settings
# at boot, written into a stand-in tree (sys/ and data/ as the Walkman has them).
#
#   sh source/tests/zx300-tune/run-tests.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
TUNE="$HERE/../../targets/nw-zx300/bin/kernel-tune.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/kernel-tune-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
N=0
ok() { N=$((N + 1)); echo "ok $N - $*"; }
fail() { echo "not ok - $*"; exit 1; }
is() { [ "$(cat "$1")" = "$2" ] || fail "$1: '$(cat "$1")', expected '$2'"; }
has() { grep -q -x -F "$2" "$1" || { cat "$1"; fail "$1 lacks '$2'"; }; }
lacks() { ! grep -q -F "$2" "$1" || { cat "$1"; fail "$1 has '$2'"; }; }

tree() {   # DIR [nocard]: the Walkman's files as Sony leaves them
    T=$1
    mkdir -p "$T/sys/block/zram0" "$T/data/sony-peq/runtime"
    echo 0 > "$T/sys/block/zram0/disksize"
    for d in mmcblk0 mmcblk1; do
        [ "$d" = mmcblk1 ] && [ "${2:-}" = nocard ] && continue
        mkdir -p "$T/sys/block/$d/queue"
        echo "noop deadline [cfq]" > "$T/sys/block/$d/queue/scheduler"
        echo 1 > "$T/sys/block/$d/queue/add_random"
        echo 128 > "$T/sys/block/$d/queue/read_ahead_kb"
    done
}

# A boot: the flash I/O settings, what it set listed.
T=$WORK/boot; tree "$T"
sh "$TUNE" "$T"
S=$T/data/sony-peq/runtime/kernel-tune.txt
for d in mmcblk0 mmcblk1; do
    is "$T/sys/block/$d/queue/scheduler" deadline
    is "$T/sys/block/$d/queue/add_random" 0
    has "$S" "/sys/block/$d/queue/scheduler deadline"
    has "$S" "/sys/block/$d/queue/add_random 0"
done
ok "eMMC and card: deadline, no entropy from their timings"
is "$T/sys/block/mmcblk1/queue/read_ahead_kb" 512
is "$T/sys/block/mmcblk0/queue/read_ahead_kb" 128
has "$S" "/sys/block/mmcblk1/queue/read_ahead_kb 512"
ok "the card reads 512 KB ahead; the eMMC keeps Sony's 128 KB"
# zram must stay off: Sony's 3.10 kernel deadlocks once a zram swap is used (the script's notes).
is "$T/sys/block/zram0/disksize" 0
lacks "$S" zram
! grep -v '^[[:space:]]*#' "$TUNE" | grep -q -E 'zram|swapon|mkswap' || fail "kernel-tune.sh uses zram or swap"
ok "no compressed swap (it deadlocks this kernel)"

# Run again: the same settings, listed again.
sh "$TUNE" "$T"
has "$S" "/sys/block/mmcblk0/queue/scheduler deadline"
[ "$(wc -l < "$S")" -eq 5 ] || { cat "$S"; fail "expected 5 lines"; }
ok "a second run lists the same five settings"

# tune-off: nothing changes.
T=$WORK/off; tree "$T"
: > "$T/data/sony-peq/runtime/tune-off"
sh "$TUNE" "$T"
is "$T/sys/block/mmcblk0/queue/scheduler" "noop deadline [cfq]"
is "$T/sys/block/mmcblk1/queue/read_ahead_kb" 128
has "$T/data/sony-peq/runtime/kernel-tune.txt" "off: /data/sony-peq/runtime/tune-off"
ok "tune-off changes nothing"

# No card in the slot: the eMMC is still set, nothing about the card.
T=$WORK/nocard; tree "$T" nocard
sh "$TUNE" "$T"
is "$T/sys/block/mmcblk0/queue/scheduler" deadline
lacks "$T/data/sony-peq/runtime/kernel-tune.txt" mmcblk1
[ ! -e "$T/sys/block/mmcblk1" ] || fail "made a card's files"
ok "without a card: the eMMC only"

# A setting the kernel refuses (a read-only file): said so, the rest still set.
T=$WORK/refused; tree "$T"
chmod 444 "$T/sys/block/mmcblk0/queue/add_random"
if [ "$(id -u)" != 0 ]; then
    sh "$TUNE" "$T"
    has "$T/data/sony-peq/runtime/kernel-tune.txt" "/sys/block/mmcblk0/queue/add_random 0 (refused)"
    is "$T/sys/block/mmcblk1/queue/scheduler" deadline
    ok "a refused setting is listed as refused"
fi
echo "kernel-tune: $N checks"
