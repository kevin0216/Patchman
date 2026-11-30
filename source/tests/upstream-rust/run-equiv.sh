#!/bin/sh
# run-equiv.sh — drive every verb of sony-peq-profile and the sony-peq-ui protocol, record everything.
# Runs inside an ARM-capable Linux container (busybox sh), as root:
#   /b/profile, /b/ui-helper   binaries under test (read-only)
#   /c/profiles/*.txt          corpus from make-corpus.py (read-only)
#   /fx/hpeq_fixture.txt       Cinder's sound-service fixture (read-only)
#   /r                         results (one file per case; output files copied byte for byte)
# Two runs (old binaries, new binaries) in fresh containers use identical paths, so their /r trees
# must be identical: diff -r.
set -u
P=/b/profile
U=/b/ui-helper
C=/c/profiles
R=/r
mkdir -p "$R/profile" "$R/files" "$R/ui" /t

snap() { # PATH...: describe files after a case (contents copied to $R/files)
    for p in "$@"; do
        if [ -L "$p" ]; then echo "--- $p symlink"
        elif [ -d "$p" ]; then echo "--- $p directory: $(ls -A "$p" | tr '\n' ' ')"
        elif [ -f "$p" ]; then
            echo "--- $p $(sha256sum < "$p" | cut -d' ' -f1) $(wc -c < "$p") bytes"
            cp "$p" "$R/files/$CASE.$(basename "$p")"
        else echo "--- $p absent"; fi
    done
}
rec() { # NAME CMD...: run, record exit status, stdout, stderr
    CASE=$1; shift
    "$@" > /t/.out 2> /t/.err
    rc=$?
    { echo "\$ $*"; echo "rc=$rc"; echo "--- stdout"; cat /t/.out; echo "--- stderr"; cat /t/.err; } > "$R/profile/$CASE.txt"
}
note() { cat >> "$R/profile/$CASE.txt"; }

# --- usage ---------------------------------------------------------------------------------------
rec usage-none $P
rec usage-help $P help
rec usage-check-1 $P check
rec usage-check-3 $P check a b
rec usage-compile-2 $P compile a
rec usage-select-2 $P select a
rec usage-apply-2 $P apply a
rec usage-off-1 $P off
rec usage-off-3 $P off a b
rec usage-ui-none $U
rec usage-ui-serve-2 $U serve a
rec usage-ui-other $U check a b

# --- check and compile over the whole corpus ------------------------------------------------------
for f in "$C"/*.txt; do
    b=$(basename "$f" .txt)
    rec "check-$b" $P check "$f"
    rm -rf /t/o
    rec "compile-$b" $P compile "$f" /t/o/control
    { echo "--- dir: $(ls -A /t/o 2>/dev/null | tr '\n' ' ')"; snap /t/o/control; } | note
done
rec check-missing $P check /t/does-not-exist.txt
mkdir -p /t/adir
rec check-directory $P check /t/adir
CASE=fixture-match
rm -rf /t/o; $P compile "$C/case-hpeq-fixture-source.txt" /t/o/control > /dev/null 2>&1
tr -d '\r' < /fx/hpeq_fixture.txt > /t/fixture.lf   # Patchman's copy has CRLF line ends; Cinder's has LF
if cmp -s /t/o/control /t/fixture.lf; then echo "control == hpeq_fixture.txt (LF)" > "$R/profile/$CASE.txt"
else echo "control != hpeq_fixture.txt (LF)" > "$R/profile/$CASE.txt"; fi

# --- compile edge cases ------------------------------------------------------------------------
G="$C/case-gate-4band.txt"
: > /t/plainfile
rec compile-parent-is-file $P compile "$G" /t/plainfile/control
rec compile-root-output $P compile "$G" /
rm -rf /t/x; rec compile-dotdot-name $P compile "$G" /t/x/..
mkdir -p /t/rel; CASE=compile-relative-output; ( cd /t/rel && rec compile-relative-output $P compile "$G" control ); snap /t/rel/control | note
rm -rf /t/odir; mkdir -p /t/odir/keep
rec compile-output-is-dir $P compile "$G" /t/odir
echo "--- leftovers: $(ls -A /t | grep -c '^\.odir\.' )" | note
printf 'old filters' > /t/over; rec compile-overwrite $P compile "$G" /t/over; snap /t/over | note

# --- select ------------------------------------------------------------------------------------
setup_sel() {
    rm -rf /t/peq /t/sel; mkdir -p /t/peq /t/sel
    cp "$G" /t/peq/Gate.txt; cp "$G" /t/peq/Gate.TXT
    cp "$C/case-shelf.txt" "/t/peq/Other IEM.txt"
    cp "$C/case-nan-gain.txt" /t/peq/Bad.txt
    printf 'old filters' > /t/sel/control
}
sel() { # NAME ACTIVE_TXT_PRINTF_FORMAT
    setup_sel; printf "$2" > /t/peq/active.txt
    rec "select-$1" $P select /t/peq /t/sel/control; snap /t/sel/control | note
}
setup_sel; rm -f /t/peq/active.txt; rec select-no-active $P select /t/peq /t/sel/control; snap /t/sel/control | note
sel off 'off\n'
sel off-bom-crlf '\357\273\277OFF\r\n'
sel gate 'Gate.txt\n'
sel gate-bom-crlf '\357\273\277Gate.txt\r\n'
sel space-name 'Other IEM.txt'
sel upper-ext 'Gate.TXT\n'
sel dotdot '../Gate.txt'
sel subdir 'sub/other.txt'
sel backslash 'C:\\other.txt'
sel active-itself 'active.txt'
sel empty ''
sel two-lines 'one.txt\ntwo.txt'
sel missing 'missing.txt\n'
sel no-ext 'Gate\n'
sel bad-profile 'Bad.txt\n'
sel too-long "$(head -c 1100 /dev/zero | tr '\0' a).txt"
setup_sel; mkdir /t/peq/active.txt; rec select-active-is-dir $P select /t/peq /t/sel/control; snap /t/sel/control | note
setup_sel; printf 'Gate.txt\n' > /t/peq/active.txt; mkdir -p /contents; : > /contents/peq_off
rec select-peq-off $P select /t/peq /t/sel/control; snap /t/sel/control | note; rm -f /contents/peq_off
setup_sel; printf 'Gate.txt\n' > /t/peq/active.txt
rec select-nested-output $P select /t/peq /t/sel/new/deeper/control; snap /t/sel/new/deeper/control | note
rec select-missing-dir $P select /t/no-such-dir /t/sel/control; snap /t/sel/control | note
setup_sel; printf 'off\n' > /t/peq/active.txt; rm -f /t/sel/control; mkdir -p /t/sel/control/x
rec select-off-output-is-dir $P select /t/peq /t/sel/control; snap /t/sel/control | note

# --- apply and off -------------------------------------------------------------------------------
ap() { # NAME INPUT
    rm -rf /t/ap; mkdir -p /t/ap; printf 'old filters' > /t/ap/control
    rec "apply-$1" $P apply "$2" /t/ap/control; snap /t/ap/control | note
}
ap valid "$G"
ap autoeq "$C/case-autoeq-10band.txt"
ap missing-input /t/none.txt
ap invalid "$C/case-nan-gain.txt"
ap input-is-dir /t/adir
mkdir -p /contents; : > /contents/peq_off; ap peq-off "$G"; rm -f /contents/peq_off
printf 'x' > /t/offf; rec off-existing $P off /t/offf; snap /t/offf | note
rec off-missing $P off /t/offf; snap /t/offf | note
rm -rf /t/offd; mkdir -p /t/offd/x; rec off-dir $P off /t/offd; snap /t/offd | note

# --- alarm(5): a profile read that never returns ends after 5 s -----------------------------------
rm -f /t/fifo; mkfifo /t/fifo
rec alarm-fifo $P check /t/fifo

# --- sony-peq-ui serve ---------------------------------------------------------------------------
RT=/t/u/data/sony-peq/runtime
PD=/t/u/contents/PEQ
rm -rf /t/u; mkdir -p "$RT" "$PD"
echo 100 > "$RT/cinder_mono_shim"
cp "$G" "$PD/Gate.txt"
cp "$C/case-shelf.txt" "$PD/Shelf.txt"
cp "$C/case-nan-gain.txt" "$PD/Bad.txt"
cp "$C/case-autoeq-10band.txt" "$PD/autoeq ParametricEQ.txt"
printf x > "$PD/Quote\".txt"
printf x > "$PD/tab	name.txt"
printf x > "$PD/$(printf 'ctl\001.txt')"
printf x > "$PD/Ünïcode ✓.txt"
printf x > "$PD/readme.md"
mkdir "$PD/Folder.txt"
ln -s Gate.txt "$PD/Link.txt"
N=0
usnap() { # NAME
    N=$((N + 1)); s=$(printf '%02d-%s' "$N" "$1")
    {
        echo "== $s"
        for f in "$RT/ui-state.json" "$PD/active.txt" "$RT/ui-last-profile"; do
            if [ -f "$f" ]; then echo "--- $(basename "$f"):"; cat "$f"; echo; else echo "--- $(basename "$f") absent"; fi
        done
        if [ -f "$RT/cinder_hpeq" ]; then echo "--- cinder_hpeq $(sha256sum < "$RT/cinder_hpeq" | cut -d' ' -f1)"; cp "$RT/cinder_hpeq" "$R/ui/$s.cinder_hpeq"
        elif [ -d "$RT/cinder_hpeq" ]; then echo "--- cinder_hpeq directory"; else echo "--- cinder_hpeq absent"; fi
        echo "--- runtime: $(ls -A "$RT" | sort | tr '\n' '|')"
        echo "--- profiles: $(ls -A "$PD" | sort | tr '\n' '|')"
    } > "$R/ui/$s.txt"
}
inode() { stat -c %i "$RT/ui-state.json" 2>/dev/null || echo none; }
send() { # NAME PRINTF_FORMAT [via-write]
    before=$(inode)
    if [ "${3:-}" = via-write ]; then printf "$2" > "$RT/ui-command"
    else printf "$2" > "$RT/.cmd"; mv "$RT/.cmd" "$RT/ui-command"; fi
    i=0; while [ "$(inode)" = "$before" ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
    [ $i -ge 300 ] && echo "TIMEOUT waiting for ui-state.json" >> "$R/ui/timeouts.txt"
    usnap "$1"
}
$U serve "$PD" "$RT" > /t/ui.log 2>&1 &
UPID=$!
i=0; while [ ! -f "$RT/ui-state.json" ] && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
sleep 0.3
usnap initial
send refresh 'r1\nrefresh'
send load-gate 'r2\nload\nGate.txt'
send load-shelf 'r3\nload\nShelf.txt'
send off 'r4\noff'
send dotdot 'r5\nload\n../Gate.txt'
send bad-profile 'r6\nload\nBad.txt'
send missing 'r7\nload\nMissing.txt'
send unknown-verb 'r8\nexec\nanything'
send bad-id 'bad id!\nrefresh'
send extra-line 'r9\nload\nGate.txt\nextra'
send long-id "$(head -c 65 /dev/zero | tr '\0' a)\nrefresh"
send huge-command "r10\nload\n$(head -c 1100 /dev/zero | tr '\0' b).txt"
send load-autoeq 'r11\nload\nautoeq ParametricEQ.txt'
: > /t/u/data/sony-peq/off
send backend-off 'r12\nload\nGate.txt'
rm -f /t/u/data/sony-peq/off
: > /t/u/contents/peq_off
send peq-off-refresh 'r13\nrefresh'
rm -f /t/u/contents/peq_off
mv "$RT/cinder_mono_shim" "$RT/shim.away"
send no-shim 'r14\nload\nShelf.txt'
mv "$RT/shim.away" "$RT/cinder_mono_shim"
send symlink 'r15\nload\nLink.txt'
send load-gate-again 'r16\nload\nGate.txt'
rm -f "$PD/active.txt"; mkdir "$PD/active.txt"
send active-is-dir 'r17\nload\nShelf.txt'
rmdir "$PD/active.txt"; printf 'Gate.txt\n' > "$PD/active.txt"
rm -f "$RT/cinder_hpeq"; mkdir "$RT/cinder_hpeq"
send control-is-dir 'r18\nload\nShelf.txt'
rmdir "$RT/cinder_hpeq"
k=0; while [ $k -le 128 ]; do : > "$PD/$(printf 'p%03d.txt' $k)"; k=$((k + 1)); done
send too-many 'r19\nrefresh'
rm -f "$PD"/p[0-9][0-9][0-9].txt
kill -HUP $UPID; sleep 1
if kill -0 $UPID 2>/dev/null; then echo "alive after SIGHUP" > "$R/ui/sighup.txt"; else echo "died on SIGHUP" > "$R/ui/sighup.txt"; fi
send after-hup 'r20\nrefresh'
CASE=ui-second-instance; rec ui-second-instance $U serve "$PD" "$RT"
send close-write 'r21\nload\nShelf.txt' via-write
rm -f "$RT/ui-state.json"; mkdir "$RT/ui-state.json"
printf 'r22\nrefresh' > "$RT/.cmd"; mv "$RT/.cmd" "$RT/ui-command"
i=0; while kill -0 $UPID 2>/dev/null && [ $i -lt 300 ]; do sleep 0.1; i=$((i + 1)); done
wait $UPID; echo "serve exited rc=$?" > "$R/ui/exit.txt"
cp /t/ui.log "$R/ui/serve.log"

# Error paths of serve itself.
rec ui-runtime-under-file $U serve "$PD" /t/plainfile/rt
rec ui-runtime-root $U serve /t/u/contents/PEQ /
# The panic location names the build machine's source path, and the thread id is a pid: normalise both.
sed -i -e 's#panicked at .*/ui-core\.rs:#panicked at <path>/ui-core.rs:#' -e "s#thread 'main' ([0-9]*)#thread 'main' (<tid>)#" "$R/profile/ui-runtime-root.txt"
echo done > "$R/DONE"
