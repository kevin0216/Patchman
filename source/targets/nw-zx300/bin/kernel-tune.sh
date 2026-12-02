#!/bin/sh
# NW-ZX300 kernel settings, run once per boot by the boot guard
# Never enable zram (3.10 kernel deadlocks on zram swap, boot loop)
P=${1:-}
OUT=$P/data/sony-peq/runtime/kernel-tune.txt
if [ -f "$P/data/sony-peq/runtime/tune-off" ]; then
    { echo "off: /data/sony-peq/runtime/tune-off" > "$OUT"; } 2>/dev/null
    exit 0
fi
{ : > "$OUT"; } 2>/dev/null
say() { { echo "$*" >> "$OUT"; } 2>/dev/null; }
set_to() {   # FILE VALUE: only files the kernel has, logged when taken
    [ -f "$P$1" ] || return 0
    if { echo "$2" > "$P$1"; } 2>/dev/null; then say "$1 $2"; else say "$1 $2 (refused)"; fi
}

for d in mmcblk0 mmcblk1; do
    set_to /sys/block/$d/queue/scheduler deadline
    set_to /sys/block/$d/queue/add_random 0
done
set_to /sys/block/mmcblk1/queue/read_ahead_kb 512
exit 0
