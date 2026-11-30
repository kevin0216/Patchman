#!/usr/bin/env bash
# test-musl-tools.sh OLD NEW RESULTS — run the shipped (OLD) and Cortex-A7 (NEW) static musl programs
# side by side under qemu-arm (Docker linux/arm/v7, QEMU_CPU=cortex-a7: exactly the A7's instruction
# set, so an instruction the player's CPU lacks would fault) and compare everything they produce.
# OLD and NEW are folders holding qjs, wifid, wrapper, year-builder. Mac-side only; nothing touches a device.
#
# The busybox shell used inside the containers is the device's own (glibc, from ROOTFS and RLIB).
# Fixtures are made in RESULTS/fixtures: gen/make-player.py (qjs: a synthetic prepared player and
# netplayd's compile/solve scripts), gen/make-yeardb.py (year-builder databases and photos), copies of
# source/tests/test-years.py and test-photos.py whose only change is the per-run timeout (8 s -> 90 s:
# every run here starts a qemu container), and envdump (envdump.c, built with the stock toolchain).
#
#   QJS_SRC      quickjs-ng 0.18.0 source tree (its tests/)      SOLVER   bin/yt-solver
#   RLIB         the device's /lib (glibc 2.23)                  ROOTFS   the device's system image (busybox, libcutils)
#   REPO         Patchman checkout (source/tests)
#   ENVDUMP      optional: a static ARM envdump already built
#   TC_VOLUME    Docker volume with the musl.cc toolchain at userland/arm-linux-musleabihf-cross, to build
#                envdump (default patchman-zx300-wifi-work, mounted read-only)
#   SECTIONS     which parts to run (default "cpu qjs wrapper wifid year")
#   VERSIONS     which side(s) to run now (default "old new"); comparisons need both sides' results in RESULTS
#
# Defaults: REPO three folders up from here, SOLVER its bin/yt-solver, QJS_SRC build-qjs.sh's unpacked
# tree in /Volumes/Data/patchman-zx300-work/ytmusic/qjs-src/quickjs-0.18.0, RLIB and ROOTFS the work
# folder's zx500/rlib and zx300-rootfs. For the package, NEW is a folder with targets/nw-zx300/bin/qjs,
# bin/wifid, bin/upstream/hagodaemon (as wrapper) and bin/upstream/album-year-cache (as year-builder);
# OLD the same four of r40/v1.5.1, all executable (chmod 755: the work folder's bundle/ keeps its members
# 0644, and a non-executable OLD shows up as DIFFERENT "Permission denied" cases). Pass: no DIFFERENT line in RESULTS/SUMMARY.txt (and SIGILL on the
# Cortex-A8 for the new qjs in section 0). Containers run with --network none.
set -uo pipefail
OLD=$(cd "$1" && pwd); NEW=$(cd "$2" && pwd); R=$3
HERE="$(cd "$(dirname "$0")" && pwd)"
W=/Volumes/Data/patchman-zx300-work
REPO="${REPO:-$(cd "$HERE/../../.." && pwd)}"
SOLVER="${SOLVER:-$REPO/source/targets/nw-zx300/bin/yt-solver}" QJS_SRC="${QJS_SRC:-$W/ytmusic/qjs-src/quickjs-0.18.0}"
RLIB="${RLIB:-$W/zx500/rlib}" ROOTFS="${ROOTFS:-$W/zx300-rootfs}"
IMAGE=patchman-a7-musl-tools:1     # an empty linux/arm/v7 image (FROM scratch)
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    d=$(mktemp -d); echo "empty arm/v7 image for qemu runs" >"$d/README"; printf 'FROM scratch\nCOPY README /README\n' >"$d/Dockerfile"
    docker build -q --platform linux/arm/v7 -t "$IMAGE" "$d" >/dev/null; rm -rf "$d"
fi
mkdir -p "$R"; R=$(cd "$R" && pwd)
FIX="$R/fixtures"; mkdir -p "$FIX/w" "$FIX/pytests/tests"
[ -f "$FIX/w/player.js" ] || python3 -I "$HERE/gen/make-player.py" "$FIX/w" >/dev/null
cp "$HERE/math.js" "$FIX/w/math.js"
[ -f "$FIX/ydb/big.db" ] || python3 -I "$HERE/gen/make-yeardb.py" "$FIX/ydb" >/dev/null
for py in test-years.py test-photos.py; do
    sed 's/timeout=8)/timeout=90)/' "$REPO/source/tests/$py" >"$FIX/pytests/tests/$py"
    [ "$(diff "$REPO/source/tests/$py" "$FIX/pytests/tests/$py" | grep -c '^[<>]')" = 2 ] || { echo "unexpected $py" >&2; exit 1; }
done
if [ -z "${ENVDUMP:-}" ]; then
    ENVDUMP="$FIX/envdump"
    [ -x "$ENVDUMP" ] || docker run --rm --network none --platform linux/amd64 -v "${TC_VOLUME:-patchman-zx300-wifi-work}:/tc:ro" -v "$HERE:/h:ro" -v "$FIX:/f" \
        patchman-zx300-wifi-build:1 bash -c 'PATH=/tc/userland/arm-linux-musleabihf-cross/bin:$PATH; arm-linux-musleabihf-gcc -static -O2 -s -o /f/envdump /h/envdump.c'
fi
CPU=(-e QEMU_CPU=cortex-a7)
SH=(-v "$RLIB:/lib:ro" -v "$ROOTFS/lib:/syslib:ro" -e LD_LIBRARY_PATH=/syslib -v "$ROOTFS/xbin/busybox:/bin/busybox:ro")
arm() { docker run --rm --network none --platform linux/arm/v7 "${CPU[@]}" "$@"; }
SECTIONS="${SECTIONS:-cpu qjs wrapper wifid year}"; VERSIONS="${VERSIONS:-old new}"
want() { case " $SECTIONS " in *" $1 "*) return 0;; esac; return 1; }
runv() { case " $VERSIONS " in *" $1 "*) return 0;; esac; return 1; }
summary="$R/SUMMARY.txt"; [ "$VERSIONS" = "old new" ] && : >"$summary" || touch "$summary"
same() { # LABEL FILE_A FILE_B
    if cmp -s "$2" "$3"; then echo "same       $1" | tee -a "$summary"; else echo "DIFFERENT  $1 ($2 vs $3)" | tee -a "$summary"; fi
}

if want cpu; then
echo "## 0. CPU check: the new binaries need the A7's ARMv7 features; on a Cortex-A8 (no SDIV/UDIV, no VFPv4) they must fault" | tee -a "$summary"
for v in $VERSIONS; do
    for c in cortex-a7 cortex-a8; do
        # (after "uncaught target signal 4" this qemu-arm can hang instead of exiting: killed after 90 s)
        cname=pm-a7-cpu-$v-$c-$$
        docker run -d --name "$cname" --network none --platform linux/arm/v7 -e QEMU_CPU=$c -v "$([ $v = old ] && echo "$OLD" || echo "$NEW"):/t:ro" "$IMAGE" \
            /t/qjs -e 'var s=0; for (var i=1;i<200000;i++) s=(s + ((i*7919)%13) + Math.floor(1e6/i)) | 0; console.log(s, 10/3, Math.fround(1.1)*3)' >/dev/null
        for i in $(seq 1 90); do [ "$(docker inspect -f '{{.State.Running}}' "$cname")" = true ] || break; sleep 1; done
        docker kill "$cname" >/dev/null 2>&1
        rc=$(docker inspect -f '{{.State.ExitCode}}' "$cname"); out=$(docker logs "$cname" 2>&1); docker rm "$cname" >/dev/null
        printf '   %-3s qjs on %-9s exit %3s  %s\n' $v $c $rc "$(echo "$out" | tr '\n' ' ' | cut -c1-80)" | tee -a "$summary"
    done
done
fi

if want qjs; then
echo "## 1. qjs" | tee -a "$summary"
mkdir -p "$R/qjs"
for v in $VERSIONS; do
    B=$([ $v = old ] && echo "$OLD" || echo "$NEW")
    o="$R/qjs/$v"; rm -rf "$o"; mkdir -p "$o/w"; cp "$FIX/w/"* "$o/w/"
    # a) usage text, b) the quickjs-ng tests, c) netplayd's compile and solve, d) the yt-dlp ejs solver scripts
    arm -v "$B:/t:ro" -v "$QJS_SRC:/q:ro" -v "$o:/o" -v "$o/w:/w" -v "$SOLVER:/solver:ro" "${SH[@]}" "$IMAGE" /bin/busybox sh -c '
        BB=/bin/busybox; Q=/t/qjs
        $Q -h >/o/usage.txt 2>&1; echo "exit=$?" >>/o/usage.txt
        $Q /w/math.js >/o/math.txt 2>&1; echo "exit=$?" >>/o/math.txt
        cd /q
        for f in tests/*.js; do
            case "$f" in tests/fixture_*|tests/microbench.js|tests/empty.js|tests/test_worker_module.js|tests/assert.js) continue ;; esac
            n=$($BB basename "$f" .js)
            $BB timeout -t 300 $Q "$f" >/o/t-$n.txt 2>&1; echo "exit=$?" >>/o/t-$n.txt
        done
        cd /
        ( ulimit -v 196608; $BB timeout -t 120 $Q --std --memory-limit 64000 --script /w/compile.js ) >/o/compile.txt 2>&1; echo "exit=$?" >>/o/compile.txt
        $BB mv /w/player.qbc.tmp /w/player.qbc
        ( ulimit -v 196608; $BB timeout -t 60 $Q --std --memory-limit 24000 --script /w/solve.js ) >/o/solve.txt 2>&1; echo "exit=$?" >>/o/solve.txt
        { $BB cat /solver/yt.solver.lib.min.js; echo; echo "Object.assign(globalThis, lib);"; $BB cat /solver/yt.solver.core.min.js; echo; $BB cat /w/ejs-tail.js; } >/w/ejs.js
        $BB timeout -t 300 $Q --std --script /w/ejs.js >/o/ejs.txt 2>&1; echo "exit=$?" >>/o/ejs.txt
        ( cd /q && $BB timeout -t 600 $Q tests/microbench.js ) >/o/microbench.txt 2>&1; echo "exit=$?" >>/o/microbench.txt
    '
    cp "$o/w/player.qbc" "$o/player.qbc" 2>/dev/null
done
[ -d "$R/qjs/old" ] && [ -d "$R/qjs/new" ] && {
for f in "$R/qjs/old/"*.txt; do
    b=$(basename "$f"); [ "$b" = microbench.txt ] && continue
    same "qjs $b" "$f" "$R/qjs/new/$b"
done
same "qjs player.qbc (netplayd's stripped bytecode of the test player)" "$R/qjs/old/player.qbc" "$R/qjs/new/player.qbc"
echo "   tests run: $(ls "$R/qjs/old" | grep -c '^t-'); failing (exit != 0) old: $(grep -l '^exit=[1-9]' "$R/qjs/old/"t-*.txt | wc -l | tr -d ' '), new: $(grep -l '^exit=[1-9]' "$R/qjs/new/"t-*.txt | wc -l | tr -d ' ')" | tee -a "$summary"
}
fi

if want wrapper; then
echo "## 2. wrapper (hagodaemon wrapper)" | tee -a "$summary"
mkdir -p "$R/wrapper"
for v in $VERSIONS; do
    B=$([ $v = old ] && echo "$OLD" || echo "$NEW")
    s="$R/wrapper/sandbox-$v"; rm -rf "$s"; mkdir -p "$s/system" "$s/data" "$s/contents" "$s/tools"
    cp "$ENVDUMP" "$s/tools/envdump"
    arm -v "$B:/t:ro" -v "$HERE:/h:ro" -v "$s/system:/system" -v "$s/data:/data" -v "$s/contents:/contents" -v "$s/tools:/tools:ro" \
        "${SH[@]}" "$IMAGE" /bin/busybox sh /h/wrapper-cases.sh /t/wrapper >"$R/wrapper/$v.txt" 2>&1
done
[ -f "$R/wrapper/old.txt" ] && [ -f "$R/wrapper/new.txt" ] && \
same "wrapper: $(grep -c '^===' "$R/wrapper/old.txt") cases (argv/env handed to Sony's binary, exit codes, messages)" "$R/wrapper/old.txt" "$R/wrapper/new.txt"
fi

if want wifid; then
echo "## 3. wifid (no radio: command files, saved networks, wifi.json, log)" | tee -a "$summary"
mkdir -p "$R/wifid"
for v in $VERSIONS; do
    B=$([ $v = old ] && echo "$OLD" || echo "$NEW")
    s="$R/wifid/sandbox-$v"; rm -rf "$s"; mkdir -p "$s/tmp" "$s/data" "$s/wifi" "$s/out"
    arm --cap-drop ALL --cap-add CHOWN --cap-add FOWNER --cap-add DAC_OVERRIDE --cap-add SETUID --cap-add SETGID \
        -v "$B:/t:ro" -v "$HERE:/h:ro" -v "$s/tmp:/tmp" -v "$s/data:/data" -v "$s/wifi:/system/vendor/patchman/wifi" -v "$s/out:/o" \
        -v "$ROOTFS/xbin/busybox:/xbin/busybox:ro" "${SH[@]}" "$IMAGE" /bin/busybox sh /h/wifid-cases.sh /t/wifid /o >"$R/wifid/$v.run.txt" 2>&1
    # not installed / not root
    arm -v "$B:/t:ro" "$IMAGE" /t/wifid >"$s/out/90-not-installed.txt" 2>&1; echo "exit=$?" >>"$s/out/90-not-installed.txt"
    arm --user 1000:1000 -v "$B:/t:ro" "$IMAGE" /t/wifid >"$s/out/91-not-root.txt" 2>&1; echo "exit=$?" >>"$s/out/91-not-root.txt"
done
[ -d "$R/wifid/sandbox-old/out" ] && [ -d "$R/wifid/sandbox-new/out" ] && \
for f in "$R/wifid/sandbox-old/out/"*; do same "wifid $(basename "$f")" "$f" "$R/wifid/sandbox-new/out/$(basename "$f")"; done
fi

if want year; then
echo "## 4. year-builder" | tee -a "$summary"
mkdir -p "$R/year"
YDB="$FIX/ydb"
for v in $VERSIONS; do
    B=$([ $v = old ] && echo "$OLD" || echo "$NEW")
    o="$R/year/$v"; rm -rf "$o"; mkdir -p "$o"
    # The fixtures are copied into a tmpfs first: the builder gives itself 3 s (then writes the empty
    # script), and emulated file-system calls on a bind mount would eat that budget. time.txt (not compared)
    # shows the margin.
    arm --tmpfs /f -v "$B:/t:ro" -v "$YDB:/y:ro" -v "$o:/out" "${SH[@]}" "$IMAGE" /bin/busybox sh -c '
        BB=/bin/busybox
        $BB cp -a /y/big.db /y/huge.db /y/toobig.db /y/noschema.db /y/corrupt.db /y/photos /f/
        for c in big:big.db:/f/photos big-nophotos:big.db:/f/none huge:huge.db:/f/none toobig:toobig.db:/f/none \
                 noschema:noschema.db:/f/photos corrupt:corrupt.db:/f/photos missing:missing.db:/f/photos dbdir:photos:/f/photos usage::; do
            n=${c%%:*}; rest=${c#*:}; db=${rest%%:*}; ph=${rest#*:}
            $BB mkdir -p /out/$n
            if [ $n = usage ]; then set -- once /f/big.db; else set -- once /f/$db /out/$n $ph; fi
            t0=$($BB date +%s.%N 2>/dev/null || $BB date +%s)
            /t/year-builder "$@" >/out/$n/stdout.txt 2>/out/$n/stderr.txt; echo "exit=$?" >>/out/$n/stdout.txt
            t1=$($BB date +%s.%N 2>/dev/null || $BB date +%s)
            echo "$n $t0 $t1" >>/out/time.txt
            ( cd /out/$n && $BB ls -l | $BB awk "NR > 1 && \$NF != \"time.txt\" {print \$1, \$5, \$NF}" >listing.txt )
        done'
done
[ -d "$R/year/old" ] && [ -d "$R/year/new" ] && \
for n in $(ls "$R/year/old" | grep -v '^time.txt$'); do
    for f in $(cd "$R/year/old/$n" && ls); do same "year-builder $n/$f" "$R/year/old/$n/$f" "$R/year/new/$n/$f"; done
done
# The project's own tests (source/tests/test-years.py, test-photos.py; copies in pytests/tests whose only
# change is the per-run timeout, 8 s -> 90 s, since every run here starts a qemu container), each run of
# the builder under qemu.
for v in $VERSIONS; do
    B=$([ $v = old ] && echo "$OLD" || echo "$NEW")
    t="$R/year/pytmp-$v"; rm -rf "$t"; mkdir -p "$t"
    cat >"$R/year/run-$v.sh" <<EOF
#!/bin/sh
exec docker run --rm --network none --platform linux/arm/v7 -e QEMU_CPU=cortex-a7 -v "$B:/t:ro" -v "$t:$t" $IMAGE /t/year-builder "\$@"
EOF
    chmod +x "$R/year/run-$v.sh"
    for py in test-years.py test-photos.py; do
        ( cd "$t" && TMPDIR="$t" python3 -I "$FIX/pytests/tests/$py" "$R/year/run-$v.sh" ) >"$R/year/$v-$py.txt" 2>&1
        echo "   $v $py: $(tail -1 "$R/year/$v-$py.txt")" | tee -a "$summary"
    done
done
fi
n_diff=$(grep -c '^DIFFERENT  ' "$summary" || true); n_same=$(grep -c '^same  ' "$summary" || true)
echo; echo "compared: $n_same same, $n_diff different" | tee -a "$summary"
[ "$n_diff" = 0 ]
