#!/bin/sh
# Nextman r44 (owner's request, 2026-12-02: "optimize the base kernel with settings suitable for
# ZX300 CPU/GPU"): kernel settings for the NW-ZX300's hardware. The boot guard ($ROOT/boot.sh, run
# by Sony's bootswitcher.sh before the hagoromo services start) runs it once per boot, in the
# background, so a slow write can never hold the boot up. Runtime settings only: nothing is kept in
# the kernel, so a boot without this file is Sony's kernel as shipped. With
# /data/sony-peq/runtime/tune-off it changes nothing (from the next boot). What it set goes to
# /data/sony-peq/runtime/kernel-tune.txt.
#
#     kernel-tune.sh [PREFIX]   (a test tree holding sys/ and data/: tests/zx300-tune/run-tests.sh)
#
# Measured on the Walkman (MT8590: two Cortex-A7 at 598 MHz to 1.3 GHz, Mali-450, 467 MB of RAM,
# eMMC, microSD card):
#  * Flash I/O. The eMMC and the microSD card use the deadline scheduler instead of cfq: cfq waits
#    up to 10 ms after each reader for a disk's seek, and flash has none. Their request timings are
#    no longer fed to the entropy pool. The card reads 512 KB ahead instead of 128 KB, because music
#    files are read straight through: fewer, larger reads let it idle longer.
# Not compressed swap: never enable zram here. Sony's kernel (3.10) has staging zram's old bug:
# freeing a swapped page (zram_slot_free_notify) takes a sleeping lock under the swap spinlock. Once
# swap is really used, the Walkman deadlocks ("BUG: scheduling while atomic") and its watchdog
# restarts it. With zram set up at boot, it restarted about every 35 s.
# Left as Sony set them, because they're already right or are Sony's audio tuning:
#  * the CPU clock and hotplug. Sony's audio HAL holds 1040 MHz during playback, at the same 1.15 V
#    as 598 MHz. MediaTek's driver fixes the clock while the screen is off. pmboost raises it while
#    the screen is touched.
#  * the scheduler's 0.1 ms slices (Sony's init.rc).
#  * the GPU. The Mali-450's pixel core count is fixed at boot, and its power is off with the screen.
#  * the low-memory killer's levels.
P=${1:-}
OUT=$P/data/sony-peq/runtime/kernel-tune.txt
if [ -f "$P/data/sony-peq/runtime/tune-off" ]; then
    { echo "off: /data/sony-peq/runtime/tune-off" > "$OUT"; } 2>/dev/null
    exit 0
fi
{ : > "$OUT"; } 2>/dev/null
say() { { echo "$*" >> "$OUT"; } 2>/dev/null; }
set_to() {   # FILE VALUE: only a file the kernel has, and said when the kernel took it
    [ -f "$P$1" ] || return 0
    if { echo "$2" > "$P$1"; } 2>/dev/null; then say "$1 $2"; else say "$1 $2 (refused)"; fi
}

for d in mmcblk0 mmcblk1; do
    set_to /sys/block/$d/queue/scheduler deadline
    set_to /sys/block/$d/queue/add_random 0
done
set_to /sys/block/mmcblk1/queue/read_ahead_kb 512
exit 0
