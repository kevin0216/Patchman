#!/usr/bin/env bash
# evidence.sh OLD NEW_OUT RESULTS: CPU attributes (llvm-readelf -A) of the unstripped new builds and the
# old ones, the stripped artifacts' SHA-256 and sizes, and old-vs-new string lists (strings -a -n 5, sorted).
set -uo pipefail
OLD=$1; NEW=$2; R=$3; mkdir -p "$R/strings" "$R/attributes"
L=${LLVM:-/opt/homebrew/opt/llvm/bin}
for n in qjs wifid wrapper year-builder; do
    [ -f "$NEW/$n" ] || continue
    { echo "### llvm-readelf -A $NEW/unstripped/$n"; "$L/llvm-readelf" -A "$NEW/unstripped/$n" | grep -E 'TagName|Value|Description' | paste - - - 2>/dev/null
      echo "### llvm-readelf -A (old) $OLD/$n"; "$L/llvm-readelf" -A "$OLD/$n" | grep -E 'TagName|Value|Description' | paste - - - 2>/dev/null; } >"$R/attributes/$n.txt"
    # The strings of .rodata (where the programs' text constants are): code bytes would only add noise.
    for v in old new; do
        f=$([ $v = old ] && echo "$OLD/$n" || echo "$NEW/$n")
        "$L/llvm-objcopy" -O binary --only-section=.rodata "$f" "$R/strings/$n.$v.rodata"
        strings -a -n 4 "$R/strings/$n.$v.rodata" | sort -u >"$R/strings/$n.$v"
    done
    python3 -I "$(dirname "$0")/rodata-strings.py" "$R/strings/$n.old.rodata" "$R/strings/$n.new.rodata" >"$R/strings/$n.cstrings.txt"
    diff "$R/strings/$n.old" "$R/strings/$n.new" >"$R/strings/$n.diff"
    printf '%-13s old %8s B %s\n%-13s new %8s B %s  (strings(1) lines old-only %s, new-only %s; %s)\n' "$n" "$(wc -c <"$OLD/$n" | tr -d ' ')" "$(shasum -a 256 "$OLD/$n" | cut -c1-64)" \
        "" "$(wc -c <"$NEW/$n" | tr -d ' ')" "$(shasum -a 256 "$NEW/$n" | cut -c1-64)" "$(grep -c '^<' "$R/strings/$n.diff")" "$(grep -c '^>' "$R/strings/$n.diff")" "$(head -1 "$R/strings/$n.cstrings.txt")"
done | tee "$R/sizes-hashes.txt"
