#!/usr/bin/env bash
# Released vs rebuilt sony-peq binaries, side by side under qemu
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OLD="$(cd "$1" && pwd)"; NEW="$(cd "$2" && pwd)"; RES="$3"
SRC="${PATCHMAN_SOURCE:-$(cd "$HERE/../.." && pwd)}"      # repo's source/ folder
IMG="${IMG:-alpine:latest}"
mkdir -p "$RES"; RES="$(cd "$RES" && pwd)"
rm -rf "$RES/corpus" "$RES/fx" "$RES/old" "$RES/new" "$RES/bin"
mkdir -p "$RES/fx" "$RES/old" "$RES/new" "$RES/bin/old" "$RES/bin/new"
for b in profile ui-helper; do cp "$OLD/$b" "$RES/bin/old/$b"; cp "$NEW/$b" "$RES/bin/new/$b"; done
chmod 755 "$RES"/bin/old/* "$RES"/bin/new/*
python3 -I "$HERE/make-corpus.py" "$RES/corpus" "${N_MUTATED:-1200}" "${N_VALID:-400}"
cp "$SRC/third_party/cinder/cinder-home/tools/hpeq_fixture.txt" "$RES/fx/"
cp "$HERE/run-equiv.sh" "$RES/run-equiv.sh"
run() { # SIDE BIN_DIR
    docker run --rm --network none -v "$2":/b:ro -v "$RES/corpus":/c:ro -v "$RES/fx":/fx:ro \
        -v "$RES/run-equiv.sh":/run-equiv.sh:ro -v "$RES/$1":/r "$IMG" sh /run-equiv.sh > "$RES/$1.log" 2>&1
}
start=$(date +%s)
run old "$RES/bin/old" & a=$!
run new "$RES/bin/new" & b=$!
wait $a; wait $b
echo "both runs took $(( $(date +%s) - start )) s"
[ -f "$RES/old/DONE" ] && [ -f "$RES/new/DONE" ] || { echo "a run did not finish"; exit 1; }
printf 'cases: %s profile records, %s ui snapshots, %s output files\n' \
    "$(ls "$RES/new/profile" | wc -l | tr -d ' ')" "$(ls "$RES/new/ui" | wc -l | tr -d ' ')" "$(ls "$RES/new/files" | wc -l | tr -d ' ')"
if diff -r "$RES/old" "$RES/new" > "$RES/diff.txt"; then echo "IDENTICAL: old and new agree on every case"
else echo "DIFFERENT: see $RES/diff.txt"; head -50 "$RES/diff.txt"; exit 1; fi
