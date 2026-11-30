# quickjs-ng microbench, old and new qjs taking turns (qemu)
BB=/bin/busybox
cd /q
for r in 1 2 3; do
  for v in old new; do
    $BB timeout -t 900 /$v/qjs tests/microbench.js >/out/microbench-$v-$r.txt 2>&1
    echo "round $r $v: $($BB grep ' total ' /out/microbench-$v-$r.txt)"
  done
done
