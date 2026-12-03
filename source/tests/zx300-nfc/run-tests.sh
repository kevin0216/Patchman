#!/bin/sh
# Host tests for the card emulator (no device, no NFC chip):
#   1. tst_pmnfc   pmnfc_core.h: DES, the FeliCa engine (status errors, cut-short and 200000 random
#                  frames, each ending at an unreadable page), the card-file parser.
#   2. tst_nfcemu  the NfcService shim (nfcemu.cpp) against a stand-in for libnfc-nci: registration,
#                  answers, stop, changes, NFC off and on, refusals, the switches, (r45) Sony's
#                  screen-off stop held back. Run twice: the second time with the off switch present.
#   3. pmnfc       card / felica / selftest (with the MAC and MAC_A answers against lite-mac-ref.py),
#                  and `serve` end to end: card files in, panel commands in, the shim's status in;
#                  state.json and the active card out.
#
#   sh source/tests/zx300-nfc/run-tests.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
NATIVE="$HERE/../../targets/nw-zx300/native"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pmnfc-test.XXXXXX")"
SERVE=
cleanup() { if [ -n "$SERVE" ]; then kill "$SERVE" 2>/dev/null; wait "$SERVE" 2>/dev/null || true; fi; rm -rf "$WORK"; }   # (wait: 143 for the SIGTERM, which set -e would make the script's status)
trap cleanup EXIT
CXX=${CXX:-c++}
cxx() { "$CXX" -std=c++11 -O2 -Wall -Wextra -Werror -DPM_HOST -I "$NATIVE" "$@"; }   # paths may hold spaces
fail() { echo "FAIL  $*"; exit 1; }
pass() { echo "ok    $*"; }

# 1. The core.
cxx "$HERE/tst_pmnfc.cpp" -o "$WORK/tst_pmnfc"
run_suite() {   # run_suite <name> <command...>: run once, show anything but its ok lines
    name=$1; shift
    if out="$("$@" 2>&1)"; then rc=0; else rc=$?; fi
    printf '%s\n' "$out" | grep -v -e '^ok' -e '^$' -e '^PASS$' || true
    [ "$rc" -eq 0 ] || fail "$name"
    pass "$name ($(printf '%s\n' "$out" | grep -c '^ok') checks)"
}
run_suite tst_pmnfc "$WORK/tst_pmnfc"

# 2. The shim.
S="$WORK/shimtest"
mkdir -p "$S/ui" "$S/shim" "$S/runtime"
: >"$S/wake_lock"; : >"$S/wake_unlock"   # (r45: the kernel's wake lock files, here plain files)
cxx -DNFCEMU_UI_DIR="\"$S/ui\"" -DNFCEMU_SHIM_DIR="\"$S/shim\"" -DNFCEMU_LOG="\"$S/nfcemu.log\"" \
    -DNFCEMU_RUNTIME="\"$S/runtime\"" -DNFCEMU_WAKE_LOCK="\"$S/wake_lock\"" -DNFCEMU_WAKE_UNLOCK="\"$S/wake_unlock\"" \
    "$HERE/tst_nfcemu.cpp" -o "$WORK/tst_nfcemu" -lpthread
run_suite tst_nfcemu sh -c 'cd "$1" && "$2"' - "$S" "$WORK/tst_nfcemu"
rm -f "$S/shim/status" "$S/ui/active" "$S/runtime/nfcemu-keep-discovery"
: >"$S/runtime/nfcemu-off"
run_suite "tst_nfcemu with the off switch" sh -c 'cd "$1" && "$2" off' - "$S" "$WORK/tst_nfcemu"

# 3. The helper.
cxx -DPMNFC_HOST_POLL_MS=10 "$NATIVE/pmnfc.cpp" -o "$WORK/pmnfc"
P="$WORK/pmnfc"
"$P" selftest | grep -q 'selftest: PASS' || fail "selftest"
pass "pmnfc selftest"

C="$WORK/cards"
mkdir -p "$C"
printf 'type=felica\r\nidm=0101112233445566\r\nck=00112233445566778899AABBCCDDEEFF\r\n' >"$C/Lite.txt"
printf '# from a computer\nidm=0101A1B2C3D4E5F6\nsystem=0003\n' >"$C/My card.TXT"
printf 'idm=12\n' >"$C/broken.txt"
printf 'type=suica\nidm=0101112233445577\n' >"$C/Other type.txt"
printf 'idm=0102030405060708\n' >"$C/Q\"uote.txt"
printf 'junk' >"$C/._Lite.txt"
printf 'idm=0102030405060708\n' >"$C/notes.md"

"$P" card "$C/Lite.txt" >"$WORK/card.out" || fail "card"
grep -q '^type: felica$' "$WORK/card.out" && grep -q '^idm: 0101112233445566$' "$WORK/card.out" &&
    grep -q '^system: 88B4$' "$WORK/card.out" && grep -q '^card key: 00112233445566778899AABBCCDDEEFF$' "$WORK/card.out" ||
    fail "card: $(cat "$WORK/card.out")"
pass "pmnfc card reads a card file back (type, IDm, system code, card key)"
"$P" card "$C/Other type.txt" 2>"$WORK/type.err" && fail "a card type this build does not take was accepted"
grep -q 'type= must be felica' "$WORK/type.err" || fail "type error: $(cat "$WORK/type.err")"
pass "pmnfc card refuses a card type other than FeliCa"
"$P" card "$C/broken.txt" 2>"$WORK/card.err" && fail "a broken card file was accepted"
grep -q 'idm= must be 16 hex digits' "$WORK/card.err" || fail "card error: $(cat "$WORK/card.err")"
pass "pmnfc card explains a broken card file"
R="$("$P" felica "$C/Lite.txt" 10060101112233445566010B00018000 | sed -n 's/^response: //p')"
case "$R" in 1D0701011122334455660000*) [ ${#R} -eq 58 ] || fail "felica length ${#R}" ;; *) fail "felica: $R" ;; esac
pass "pmnfc felica answers a Read Without Encryption"

# r43 (owner's request): a reader writes a challenge to RC and reads blocks such as ID, CKV and WCNT
# with MAC_A, checking it under the card key (ck=). The engine's answers are checked against
# lite-mac-ref.py, a reader-side reference from nfcpy's and Qiita's code on the Mac's own 3DES.
if python3 -I -c 'import cryptography' 2>/dev/null; then
    REF="python3 -I $HERE/lite-mac-ref.py"
    $REF selftest >/dev/null || fail "lite-mac-ref.py: nfcpy's vectors"
    # nfcpy's test_authenticate exchange: key "0123456789abcdef", rc 00..0f, an all-zero ID block
    printf 'type=felica\nidm=0000000000000000\nck=37363534333231306665646362613938\n' >"$WORK/nfcpy.txt"
    OUT="$("$P" felica "$WORK/nfcpy.txt" 2008000000000000000001090001808007060504030201000F0E0D0C0B0A0908 \
        12060000000000000000010b000280828081 | sed -n 's/^response: //p')"
    W1="$(echo "$OUT" | sed -n 1p)" W2="$(echo "$OUT" | sed -n 2p)"
    [ "$W1" = 0C0900000000000000000000 ] || fail "RC write: $W1"
    Z16=0000000000000000 Z32=00000000000000000000000000000000
    [ "$W2" = "2D07${Z16}000002${Z32}CC97F1B97B8BBC79${Z16}" ] ||
        fail "MAC after RC (nfcpy's exchange): $W2"
    pass "RC written, then ID with MAC answers nfcpy's authenticate exchange (cc97f1b97b8bbc79)"
    CK=00112233445566778899AABBCCDDEEFF RCB=0F1E2D3C4B5A69788796A5B4C3D2E1F0
    printf 'type=felica\nidm=0101112233445566\nck=%s\n' "$CK" >"$WORK/ck-lite.txt"
    for BL in 82,86,90,91 82,86,91 82,91 86,90,91; do
        N=$(echo "$BL" | tr ',' '\n' | wc -l | tr -d ' ')
        ELEM=$(echo "$BL" | tr ',' '\n' | sed 's/^/80/' | tr -d '\n')
        LEN=$(printf '%02X' $((14 + 2 * N)))
        OUT="$("$P" felica "$WORK/ck-lite.txt" 20080101112233445566010900018080$RCB \
            ${LEN}060101112233445566010B00$(printf '%02X' $N)$ELEM | sed -n 's/^response: //p' | sed -n 2p)"
        DATA=$(echo "$OUT" | cut -c27-$((26 + 32 * (N - 1))))
        GOT=$(echo "$OUT" | cut -c$((27 + 32 * (N - 1)))-$((42 + 32 * (N - 1))) | tr 'A-F' 'a-f')
        WANT=$($REF mac $CK $RCB $BL "$DATA")
        [ -n "$GOT" ] && [ "$GOT" = "$WANT" ] || fail "MAC_A for blocks $BL: $GOT, the reference $WANT ($OUT)"
    done
    ID=$("$P" felica "$WORK/ck-lite.txt" 10060101112233445566010B00018082 | sed -n 's/^response: //p' | cut -c27-58)
    [ "$ID" = 01011122334455660000000000000000 ] || fail "ID block (the IDm): $ID"
    pass "MAC_A over ID, CKV and WCNT, as the reference computes it, for four block lists"
    OUT="$("$P" felica "$WORK/ck-lite.txt" 12060101112233445566010B000280918082 | sed -n 's/^response: //p')"
    case "$OUT" in 0C0701011122334455660*) ;; *) fail "MAC_A first: $OUT" ;; esac
    [ "$(echo "$OUT" | cut -c21-24)" != 0000 ] || fail "MAC_A not last was answered"
    pass "MAC_A only last (an error otherwise)"

else
    echo "skip  MAC/MAC_A against the reference (no Python cryptography package)"
fi

U="$WORK/ui" H="$WORK/shim"
RT="$WORK/runtime"; mkdir -p "$RT"   # (r45: RUNTIME-DIR, the screen-off setting)
# (r45: BACKLIGHT, the screen's backlight, lit; KEY-DEVICE, the power button's input device)
BL="$WORK/backlight"; printf '120\n' >"$BL"
KD="$WORK/keydev"; : >"$KD"
# (r45: MASS-STORAGE, the kernel's LUN file, here a plain one, empty but for its newline: off;
# APP-DIR, the app hook's folder, its state the hook's)
MS="$WORK/lun"; printf '\n' >"$MS"
AD="$WORK/app"; mkdir -p "$AD"; printf 'keys sony suspended 0 sony 1 sleep sony func 0\n' >"$AD/state"
"$P" serve "$C" "$U" "$H" "$RT" "$BL" "$KD" "$MS" "$AD" >"$WORK/serve.log" 2>&1 &
SERVE=$!
state() { cat "$U/state.json" 2>/dev/null; }
wait_for() {   # wait_for <description> <fixed string expected in state.json>
    i=0
    while [ $i -lt 200 ]; do
        state | grep -qF -- "$2" && { pass "$1"; return 0; }
        sleep 0.05
        i=$((i + 1))
    done
    fail "$1: state.json is $(state)"
}
shim() { printf '%s' "$1" >"$H/.s" && mv "$H/.s" "$H/status"; }
cmd() { printf '%s' "$2" >"$U/.cmd.$1.tmp" && mv "$U/.cmd.$1.tmp" "$U/cmd.$1"; }   # atomic (serve has no inotify in the host build)

wait_for "no shim yet: error, Card emulator unavailable" '"nfc":"error","active":"","message":"Card emulator unavailable"'
wait_for "cards listed by name, a broken file and another type marked, other files skipped" \
    '"cards":[{"name":"Lite","type":"felica","id":"0101112233445566"},{"name":"My card","type":"felica","id":"0101A1B2C3D4E5F6"},{"name":"Other type","type":"invalid","id":""},{"name":"Q\"uote","type":"felica","id":"0102030405060708"},{"name":"broken","type":"invalid","id":""}]'
[ "$(stat -f %Mp%Lp "$H" 2>/dev/null || stat -c %a "$H")" = 1777 ] || fail "shim directory mode"
pass "the shim's directory is 1777"
shim 'nfc=off
card=
error=
'
wait_for "shim says NFC off: off" '"nfc":"off"'
shim 'nfc=on
card=
error=
'
wait_for "NFC on, no card: idle" '"nfc":"idle","active":"","message":""'

cmd 0 'emulate Lite'
i=0; while [ ! -f "$U/active" ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done
grep -q '^name=Lite$' "$U/active" && grep -q '^ck=00112233445566778899AABBCCDDEEFF' "$U/active" &&
    [ "$(sed -n 's/^idm=//p' "$U/active" | tail -1)" = 0101112233445566 ] || fail "active: $(cat "$U/active" 2>/dev/null)"
[ ! -e "$U/cmd.0" ] || fail "cmd.0 was not taken"
pass "emulate: the card file goes to active for the shim, the command is taken"
shim 'nfc=on
card=0101112233445566
error=
'
wait_for "the shim registered it: emulating Lite" '"nfc":"emulating","active":"Lite"'

cmd 1 'emulate broken'
wait_for "a broken card is refused with a message" '"message":"Not a valid card file"'
cmd 3 'emulate Other type'
i=0; while [ -e "$U/cmd.3" ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done   # (taken before the next)
wait_for "a card of another type is refused with a message" '"message":"Not a valid card file","add"'
grep -q '^name=Lite$' "$U/active" || fail "a refused card replaced the active one"
cmd 2 'emulate ../cards/Lite'
wait_for "a name serve did not find is refused" '"message":"Card not found"'

kill "$SERVE"; wait "$SERVE" 2>/dev/null || true
"$P" serve "$C" "$U" "$H" "$RT" "$BL" "$KD" "$MS" "$AD" >>"$WORK/serve.log" 2>&1 &
SERVE=$!
wait_for "a restarted serve keeps the chosen card" '"nfc":"emulating","active":"Lite"'

# r45 (owner: "stop NFC Emulation when Mass Storage is on"): the kernel shares a disk with a computer
# (a LUN's file names it): the card stops, with a message, and none starts until it ends
printf 'func 6\n' >"$AD/.s" && mv "$AD/.s" "$AD/state"
printf '/dev/block/mmcblk0p29\n' >"$MS"
wait_for "mass storage on: the card stops, with a message" '"nfc":"idle","active":"","message":"Stopped for USB mass storage"'
[ ! -f "$U/active" ] || fail "mass storage on: active left for the shim"
grep -q "USB mass storage is on: the card stopped" "$WORK/serve.log" || fail "mass storage: not logged"
cmd 4 'emulate Lite'
i=0; while [ -e "$U/cmd.4" ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done
sleep 0.2
[ ! -f "$U/active" ] || fail "mass storage on: a card started"
state | grep -qF '"active":""' || fail "mass storage on: a card started: $(state)"
pass "mass storage on: no card starts"
printf '\n' >"$MS"
printf 'func 0\n' >"$AD/.s" && mv "$AD/.s" "$AD/state"
cmd 5 'emulate Lite'
wait_for "mass storage off: a card starts again" '"nfc":"emulating","active":"Lite","message":""'

cmd 3 'stop'
i=0; while [ -f "$U/active" ] && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done
[ ! -f "$U/active" ] || fail "stop left active"
wait_for "stop: idle" '"nfc":"idle","active":""'
# r45 (owner's request): emulation with the screen off (the page's Options menu): a file in
# RUNTIME-DIR, which the shim looks at when Sony's service stops NFC as the screen goes off
wait_for "screen off: not set at first" '"screenOff":false'
cmd 5 'screen-off on'
wait_for "screen-off on: set" '"screenOff":true'
[ -f "$RT/nfcemu-screen-off" ] || fail "screen-off on: no $RT/nfcemu-screen-off"
pass "screen-off on: the file for the shim"
cmd 6 'screen-off off'
wait_for "screen-off off: not set" '"screenOff":false'
[ ! -e "$RT/nfcemu-screen-off" ] || fail "screen-off off: the file left"
pass "screen-off off: the file gone"
shim 'nfc=off
card=
error=no-nfa
'
wait_for "the shim found no NFC stack: unavailable" '"message":"Card emulator unavailable"'

python3 -I -c '
import json, sys
s = json.load(open(sys.argv[1]))
names = [c["name"] for c in s["cards"]]
assert names == ["Lite", "My card", "Other type", "Q\"uote", "broken"], names
' "$U/state.json" || fail "state.json is not valid JSON"
pass "state.json is valid JSON (a quote in a card name is escaped)"

# r43: cards added on the Walkman (the page's Add a card): checked as card files are, written to the
# card folder, never over a card that is there; the card's lines never reach the log.
cmd 4 'add New card
type=felica
idm=0101AABBCCDDEEFF
ck=FFEEDDCCBBAA99887766554433221100
'
wait_for "add: a valid card is written and listed" '{"name":"New card","type":"felica","id":"0101AABBCCDDEEFF"}'
grep -q '"add":"Card added","addSeq":1' "$U/state.json" || fail "add: no Card added result: $(state)"
grep -q '^ck=FFEEDDCCBBAA99887766554433221100$' "$C/New card.txt" || fail "add: the file: $(cat "$C/New card.txt" 2>&1)"
! grep -q FFEEDDCCBBAA99887766554433221100 "$WORK/serve.log" || fail "the card key reached the log"
pass "add: the card file holds the card; the log has no card key"
cmd 5 'add Bad
idm=12
'
wait_for "add: a bad card ID is refused with its message" '"add":"A card ID is 16 hex digits","addSeq":2'
[ ! -e "$C/Bad.txt" ] || fail "a refused card was written"
cmd 6 'add new CARD
idm=0102030405060708
'
wait_for "add: a name taken (any case) is refused" '"add":"A card with this name already exists","addSeq":3'
cmd 7 'add My/card
idm=0102030405060708
'
wait_for "add: a name that is not a plain file name is refused" '"add":"Not a valid card name","addSeq":4'
cmd 0 'add Other 2
type=suica
idm=0101110000000002
'
wait_for "add: a card type this build does not take is refused" '"add":"Not a valid card","addSeq":5'
cmd 1 'add No ID
type=felica
'
wait_for "add: a card without its ID is refused" '"add":"Enter the card'"'"'s ID","addSeq":6'
[ "$(ls "$C" | grep -c '^Bad\.txt$\|^Other 2\.txt$\|^No ID\.txt$\|^card\.txt$')" = 0 ] && [ ! -d "$C/My" ] || fail "refused cards were written: $(ls "$C")"
pass "add: nothing is written for a refused card"
# r43 (owner's request): reading a card held to the N mark. serve asks the shim (ui/read), the shim
# answers (shim/read: here written by the test, as the shim would), and state.json has the card.
cmd 2 'read'
wait_for "read: waiting for a card" '"read":{"seq":1,"state":"waiting"'
grep -q '^seq=1$' "$U/read" || fail "read: the request for the shim: $(cat "$U/read" 2>&1)"
printf 'seq=1\nstate=done\nidm=0101112233445566\npmm=00F1000000014300\nsystem=88B4\nspad0=000102030405060708090A0B0C0D0E0F\n' >"$H/.r" && mv "$H/.r" "$H/read"
wait_for "read: a FeliCa card, its IDm and system code" '"read":{"seq":1,"state":"done","idm":"0101112233445566","type":"felica","system":"88B4"}'
[ ! -e "$U/read" ] || fail "read: the answered request was left"
cmd 3 'read'
wait_for "read: a second read waits again" '"read":{"seq":2,"state":"waiting"'
printf 'seq=2\nstate=done\nidm=0102030405060708\npmm=0118000000000000\nsystem=FE00\n' >"$H/.r" && mv "$H/.r" "$H/read"
wait_for "read: another FeliCa card" '"read":{"seq":2,"state":"done","idm":"0102030405060708","type":"felica","system":"FE00"}'
# r45 (owner: a splash when another reader reads the card): the shim's count of reads (shim/reads) in
# state.json, 0 before the first
state | grep -qF '"reads":0' || fail "reads: 0 before the shim counts one: $(state)"
printf '3\n' >"$H/.n" && mv "$H/.n" "$H/reads"
wait_for "reads: the shim's count of reads by other readers" '"reads":3'
# r45 (owner: "when screen is off, wake it up and show that screen", "only when keep emulating while
# screen is off is enabled"): a new read with the backlight at 0 and Emulate with screen off on
# presses the power button (KEY-DEVICE); none with the option off or the screen lit
keys() { wc -c <"$KD" | tr -d ' '; }
bump() { printf '%s\n' "$1" >"$H/.n" && mv "$H/.n" "$H/reads"; wait_for "reads: $1" "\"reads\":$1"; }
[ "$(keys)" = 0 ] || fail "wake: a press before any read"
printf '0\n' >"$BL"
bump 4
sleep 0.2
[ "$(keys)" = 0 ] || fail "wake: a press with Emulate with screen off off"
: >"$RT/nfcemu-screen-off"
bump 5
i=0; while [ "$(keys)" = 0 ] && [ $i -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
[ "$(keys)" -gt 0 ] || fail "wake: no press for a read with the screen off"
sleep 0.3                                     # (the release follows the press 60 ms later)
n=$(keys)
pass "wake: a read with the screen off and Emulate with screen off on presses the power button"
printf '120\n' >"$BL"
bump 6
sleep 0.2
[ "$(keys)" = "$n" ] || fail "wake: a press with the screen lit"
rm -f "$RT/nfcemu-screen-off"
pass "wake: no press with the screen lit or the option off"
cmd 4 'read'
wait_for "read: a third read" '"read":{"seq":3,"state":"waiting"'
cmd 5 'read-stop'
wait_for "read-stop: cancelled, the request taken back" '"read":{"seq":3,"state":"cancelled"'
[ ! -e "$U/read" ] || fail "read-stop left the request"
printf 'seq=3\nstate=done\nidm=0102030405060709\n' >"$H/.r" && mv "$H/.r" "$H/read"
sleep 0.3
grep -q '"read":{"seq":3,"state":"cancelled"' "$U/state.json" || fail "a late answer replaced the cancel: $(state)"
pass "read: a late answer after read-stop is ignored"

# r43 (owner's request): a card's menu: open (its file, for the edit form), edit (renamed, new lines;
# the emulated card follows), remove (the emulated one stops)
cmd 6 'open New card'
wait_for "open: the card file's text, for the edit form" '"open":{"seq":1,"name":"New card","text":"type=felica\u000aidm=0101AABBCCDDEEFF\u000ack=FFEEDDCCBBAA99887766554433221100"}'
cmd 7 'open Nothing'
wait_for "open: no such card: no text" '"open":{"seq":2,"name":"Nothing","text":""}'
cmd 0 'emulate New card'
i=0; while ! grep -q '^name=New card$' "$U/active" 2>/dev/null && [ $i -lt 200 ]; do sleep 0.05; i=$((i + 1)); done
grep -q '^name=New card$' "$U/active" || fail "emulate New card: $(cat "$U/active" 2>&1)"
cmd 1 'edit New card
Renamed
type=felica
idm=0101AABBCCDDEE00
'
wait_for "edit: saved under its new name with its new lines" '{"name":"Renamed","type":"felica","id":"0101AABBCCDDEE00"}'
grep -q '"add":"Card saved"' "$U/state.json" || fail "edit: no Card saved: $(state)"
[ ! -e "$C/New card.txt" ] && grep -q '^idm=0101AABBCCDDEE00$' "$C/Renamed.txt" || fail "edit: the files: $(ls "$C")"
grep -q '^name=Renamed$' "$U/active" && [ "$(sed -n 's/^idm=//p' "$U/active" | tail -1)" = 0101AABBCCDDEE00 ] ||
    fail "edit: the emulated card did not follow: $(cat "$U/active")"
pass "edit: the old file gone, the emulated card follows its new name and lines"
cmd 2 'edit Renamed
Lite
idm=0101AABBCCDDEE00
'
wait_for "edit: a name another card has is refused" '"add":"A card with this name already exists"'
cmd 3 'edit Renamed
Renamed
idm=12
'
wait_for "edit: a bad card ID is refused" '"add":"A card ID is 16 hex digits"'
grep -q '^idm=0101AABBCCDDEE00$' "$C/Renamed.txt" || fail "a refused edit changed the file"
cmd 4 'remove Renamed'
wait_for "remove: the card's file goes" '"add":"Card removed"'
[ ! -e "$C/Renamed.txt" ] && [ ! -e "$U/active" ] || fail "remove: $(ls "$C"; cat "$U/active" 2>&1)"
pass "remove: the emulated card removed: emulation stopped"
cmd 5 'remove Renamed'
wait_for "remove: a card that is not there" '"add":"Card not found"'
echo "PASS"
