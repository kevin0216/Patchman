#!/bin/sh
# run-tests.sh: runs the ARM binaries from build-tests.sh under qemu-arm (Docker's binfmt handler),
# with /t = this folder. Same environment for every run; outputs compared against libctest-old.
cd /t/out || exit 1
for p in hello libctest; do
    for v in old mix new sronly; do
        for s in "" .stripped; do
            env -i TZ=UTC LANG=C ./$p-$v$s >run-$p-$v$s.txt 2>&1; echo "exit=$?" >>run-$p-$v$s.txt
        done
    done
done
for f in run-*.txt; do
    p=$(echo "$f" | sed 's/^run-\([a-z]*\)-.*/\1/')
    if cmp -s "$f" "run-$p-old.txt"; then r=same; else r=DIFFERENT; fi
    printf '%-32s %6s lines  %s as run-%s-old.txt\n' "$f" "$(wc -l <"$f")" "$r" "$p"
done
sha256sum run-*.txt | sort | awk '{print $1}' | uniq -c | sed 's/^/   distinct output hash: /'
