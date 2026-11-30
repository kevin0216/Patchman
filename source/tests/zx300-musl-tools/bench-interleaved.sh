# bench-interleaved.sh (busybox sh, in the qemu container): quickjs-ng's microbench, old and new qjs
# alternately, 3 rounds, so both see the same host load. Under qemu these times are NOT the Cortex-A7's
# (qemu can run Thumb-2 code slower than ARM code doing the same work, and host load swings them by
# +-30%); on the player itself it is a fair old/new comparison. Under qemu:
#   docker run --rm --platform linux/arm/v7 -e QEMU_CPU=cortex-a7 -e LD_LIBRARY_PATH=/syslib \
#     -v OLD:/old:ro -v NEW:/new:ro -v QJS_SRC:/q:ro -v OUT:/out -v THIS_FOLDER:/h:ro \
#     -v RLIB:/lib:ro -v ROOTFS/lib:/syslib:ro -v ROOTFS/xbin/busybox:/bin/busybox:ro \
#     patchman-a7-musl-tools:1 /bin/busybox sh /h/bench-interleaved.sh
BB=/bin/busybox
cd /q
for r in 1 2 3; do
  for v in old new; do
    $BB timeout -t 900 /$v/qjs tests/microbench.js >/out/microbench-$v-$r.txt 2>&1
    echo "round $r $v: $($BB grep ' total ' /out/microbench-$v-$r.txt)"
  done
done
