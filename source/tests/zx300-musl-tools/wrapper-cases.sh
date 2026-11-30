# wrapper-cases.sh — run under the device's busybox sh in the qemu container (see test-musl-tools.sh).
# $1 = the wrapper binary to test. /system, /data and /contents are writable test folders; the
# wrapper's compile-time paths point into them. Sony's hagodaemon is replaced by envdump, which prints
# the argv and environment it was given. Every case starts from the same clean state.
W=$1
BB=/bin/busybox
REAL=/system/vendor/sony/bin/hagodaemon.peq-original
SHIM=/system/vendor/sony-peq/libsony_peq.so
PRE=/system/vendor/sony-peq/preload
reset() {
    $BB rm -rf /system/vendor /data/sony-peq /contents/peq_off
    $BB mkdir -p /system/vendor/sony/bin $PRE /data/sony-peq
    $BB cp /tools/envdump $REAL; $BB chmod 755 $REAL
    echo shim >$SHIM
}
run() { # NAME ENV... -- ARGS...
    name=$1; shift
    echo "=== $name"
    envs=""
    while [ "$1" != "--" ]; do envs="$envs $1"; shift; done; shift
    # shellcheck disable=SC2086
    $BB env -i $envs "$W" "$@" 2>&1
    echo "exit=$?"
}
reset; run no-service A=1 B=2 --
reset; run sound-shim A=1 B=2 -- SoundServiceFw --flag x
reset; run sound-shim-arg0 PATH=/bin -- SoundServiceFw
reset; echo svc >$PRE/SoundServiceFw.so; run sound-shim-and-service-preload A=1 -- SoundServiceFw
reset; run sound-existing-preload A=1 LD_PRELOAD=/lib/other.so Z=9 -- SoundServiceFw
reset; run sound-already-named LD_PRELOAD=/system/vendor/sony-peq/libsony_peq.so A=1 -- SoundServiceFw
reset; run sound-empty-preload LD_PRELOAD= A=1 -- SoundServiceFw
reset; : >$SHIM; run sound-empty-shim A=1 -- SoundServiceFw
reset; $BB rm -f $SHIM; run sound-no-shim A=1 -- SoundServiceFw
reset; $BB rm -f $SHIM; $BB mkdir $SHIM; run sound-shim-is-dir A=1 -- SoundServiceFw
reset; $BB touch /data/sony-peq/off; run off-switch A=1 -- SoundServiceFw
reset; $BB touch /contents/peq_off; run off-switch-msc A=1 -- SoundServiceFw
reset; echo k >$PRE/KeyService.so; run other-service-preload A=1 -- KeyService
reset; : >$PRE/KeyService.so; run other-service-empty-preload A=1 -- KeyService
reset; run other-service-none A=1 -- KeyService
reset; echo x >$PRE/Bad-Name.so; run service-name-dash A=1 -- Bad-Name
reset; echo x >/system/vendor/sony-peq/x.so; run service-name-traversal A=1 -- ../x
reset; run service-name-empty A=1 -- ""
reset; run service-name-long A=1 -- AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
long=$($BB head -c 1100 /dev/zero | $BB tr '\0' 'p')
reset; run sound-preload-too-long A=1 LD_PRELOAD=/$long -- SoundServiceFw
mid=$($BB head -c 949 /dev/zero | $BB tr '\0' 'q')
reset; echo s >$PRE/SoundServiceFw.so; run sound-preload-fits-one A=1 LD_PRELOAD=/$mid -- SoundServiceFw
many=""; i=0; while [ $i -lt 254 ]; do many="$many V$i=$i"; i=$((i+1)); done
reset; run sound-env-254 $many -- SoundServiceFw
many2="$many V254=254"
reset; run sound-env-255 $many2 -- SoundServiceFw
reset; $BB rm -f $REAL; run real-missing A=1 -- SoundServiceFw
reset; $BB chmod 644 $REAL; run real-not-executable A=1 -- KeyService
