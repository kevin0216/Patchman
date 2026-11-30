#!/usr/bin/env bash
# Run the PEQ and year harnesses under qemu, old and new libraries
set -euo pipefail
: "${RUN:?}" "${RLIB:?}" "${ROOTFS:?}"
# RLIB: device /lib, ROOTFS: device system image
IMAGE=patchman-a7-glibc-shims:1
dr() { # LIB LABEL PROGRAM ARGS...
    local lib=$1; shift
    docker run --rm --network none --platform linux/arm/v7 -v "$RLIB:/lib:ro" -v "$RUN/h:/h:ro" -v "$ROOTFS/vendor/sony/lib:/h/sony:ro" -v "$ROOTFS/lib:/h/syslib:ro" \
        -v "$RUN/data:/data" -v "$RUN/out:/out" -e LD_PRELOAD="$lib" "$IMAGE" "$@"
}
fresh() { rm -rf "$RUN/data"; mkdir -p "$RUN/data/sony-peq/runtime" "$RUN/data/sony-peq/state"; }
mkdir -p "$RUN/out"
if [ "${1:-}" = bench ]; then
    for i in 1 2 3; do for v in old new; do
        fresh; dr /h/$v/libsony_peq.so /h/SoundServiceFw-harness SoundServiceFw $v benchpass bench16 bench32 | grep '^bench'
    done; done
    exit 0
fi
for v in old new; do
    fresh
    dr /h/$v/libsony_peq.so /h/SoundServiceFw-harness SoundServiceFw $v
    cp "$RUN/data/sony-peq/runtime/cinder_mono.log" "$RUN/out/$v/cinder_mono.log"
    ls "$RUN/data/sony-peq/state" > "$RUN/out/$v/state-after.txt"
    fresh
    dr /h/$v/libalbum_years.so /h/years-harness $v
    cp "$RUN/data/sony-peq/runtime/album-native-years.log" "$RUN/out/$v/album-native-years.log"
done
