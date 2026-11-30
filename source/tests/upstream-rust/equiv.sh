#!/usr/bin/env bash
# equiv.sh — run the released and the rebuilt sony-peq-profile/sony-peq-ui side by side in ARM
# emulation (Docker's qemu binfmt; any arm64 or arm/v7 image with busybox) and compare everything.
#
#   tests/equiv.sh OLD_DIR NEW_DIR RESULTS_DIR
#
# OLD_DIR and NEW_DIR each hold "profile" and "ui-helper". Exit 0 only when every recorded byte
# (exit status, stdout, stderr, output files, ui-state.json, control files) is identical.
# For the package: OLD_DIR = the v1.5.1 payload members (profile, ui-helper; e.g. the work folder's
# bundle/), NEW_DIR = a folder with targets/nw-zx300/bin/upstream/sony-peq-profile and sony-peq-ui
# copied as profile and ui-helper (built by targets/nw-zx300/native/build-upstream-rust.sh). Both pairs
# are copied into RESULTS_DIR/bin and made executable first (bundle/ keeps its members 0644). The corpus is make-corpus.py's
# (N_MUTATED, N_VALID); run-equiv.sh is the in-container driver. PATCHMAN_SOURCE, IMG override.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OLD="$(cd "$1" && pwd)"; NEW="$(cd "$2" && pwd)"; RES="$3"
SRC="${PATCHMAN_SOURCE:-$(cd "$HERE/../.." && pwd)}"      # the repo's source/ folder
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
