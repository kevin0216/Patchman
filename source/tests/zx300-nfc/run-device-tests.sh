#!/bin/sh
# The card emulator's player builds (pmnfc, libpm_nfcemu.so, and tst_nfcemu_device as a stand-in for
# NfcService), run in an ARMv7 Linux (Docker, linux/arm/v7) on the player's own glibc 2.23: the parts
# the host tests cannot reach (inotify, the NfcService name check, dlsym through the global scope,
# glibc's mutex, the single-instance socket, readdir64).
#
#   sh source/tests/zx300-nfc/run-device-tests.sh SYSROOT_LIB
#
# SYSROOT_LIB: the player's ld-linux-armhf.so.3, libc.so.6, libdl.so.2, libpthread.so.0 (the boot
# ramdisk's /lib; docs/ZX300-PORT.md). Needs LLVM clang with the ARM target, an LLD (ld.lld, or
# rust-lld; override with CXX= and LLD=), and Docker with an arm/v7 image (IMAGE=, default
# alpine:latest; nothing is pulled: without it the test is skipped).
set -eu
SYSROOT=$(cd "$1" && pwd)
HERE="$(cd "$(dirname "$0")" && pwd)"
NATIVE="$HERE/../../targets/nw-zx300/native"
CXX=${CXX:-/opt/homebrew/opt/llvm/bin/clang++}
IMAGE=${IMAGE:-alpine:latest}
if [ -z "${LLD:-}" ]; then
    if command -v ld.lld >/dev/null 2>&1; then LLD="ld.lld"
    else LLD="$(ls "$HOME"/.rustup/toolchains/*/lib/rustlib/*/bin/rust-lld 2>/dev/null | head -1) -flavor gnu"; fi
fi
for f in ld-linux-armhf.so.3 libc.so.6 libdl.so.2 libpthread.so.0; do
    [ -e "$SYSROOT/$f" ] || { echo "missing $SYSROOT/$f" >&2; exit 1; }
done
if ! docker image inspect "$IMAGE" --format '{{.Architecture}}/{{.Variant}}' 2>/dev/null | grep -q '^arm/v7$'; then
    echo "SKIP  no arm/v7 image $IMAGE in Docker"; exit 0
fi
OUT="$(mktemp -d "${TMPDIR:-/tmp}/pmnfc-device.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
FLAGS="--target=armv7a-linux-gnueabihf -mcpu=cortex-a7 -mthumb -mfloat-abi=hard -mfpu=neon-vfpv4 -std=c++11 -O2
 -ffreestanding -nostdinc++ -fno-exceptions -fno-rtti -fno-unwind-tables -fno-asynchronous-unwind-tables
 -fno-stack-protector -fno-ident -ffunction-sections -Wall -Wextra -Wno-unused-parameter -Werror"
exe() { # NAME SOURCE EXTRA-LD-FLAGS LIBRARIES...: as build.sh's build(), without a RUNPATH
    name=$1 src=$2 extra=$3; shift 3
    # shellcheck disable=SC2086
    "$CXX" $FLAGS -fno-pic -I "$NATIVE" -c "$src" -o "$OUT/$name.o"
    # shellcheck disable=SC2086
    $LLD -m armelf_linux_eabi --dynamic-linker=/lib/ld-linux-armhf.so.3 -e _start --no-pie --gc-sections \
        --as-needed --build-id=none --hash-style=both -z noexecstack -s $extra -L "$SYSROOT" -o "$OUT/$name" "$OUT/$name.o" \
        $(for l in "$@"; do printf '%s ' "$SYSROOT/$l"; done)
}
# pmnfc: build.sh `RUNPATH= build pmnfc libc.so.6`
exe pmnfc "$NATIVE/pmnfc.cpp" "" libc.so.6
# the shim: build.sh `build_lib nfcemu`
# shellcheck disable=SC2086
"$CXX" $FLAGS -fPIC -fvisibility=default -I "$NATIVE" -c "$NATIVE/nfcemu.cpp" -o "$OUT/nfcemu.o"
# shellcheck disable=SC2086
$LLD -m armelf_linux_eabi -shared -soname libpm_nfcemu.so --gc-sections --as-needed --build-id=none --hash-style=both \
    -z noexecstack -z now -s -L "$SYSROOT" -o "$OUT/libpm_nfcemu.so" "$OUT/nfcemu.o" \
    "$SYSROOT/libdl.so.2" "$SYSROOT/libpthread.so.0" "$SYSROOT/libc.so.6"
exe tst_nfcemu_device "$HERE/tst_nfcemu_device.cpp" "--export-dynamic" libpthread.so.0 libc.so.6
rm -f "$OUT"/*.o
echo "built pmnfc ($(wc -c <"$OUT/pmnfc" | tr -d ' ') bytes), libpm_nfcemu.so ($(wc -c <"$OUT/libpm_nfcemu.so" | tr -d ' ') bytes)"

cat >"$OUT/inside.sh" <<'EOF'
set -eu
# The player's loader and glibc where the player has them (Alpine's own libc is musl, elsewhere).
cp /devlib/ld-linux-armhf.so.3 /devlib/libc.so.6 /devlib/libdl.so.2 /devlib/libpthread.so.0 /lib/
mkdir -p /data/sony-peq/runtime /tmp/patchman-log /cards
cd /t
fail() { echo "FAIL  $*"; exit 1; }
pass() { echo "ok    $*"; }

echo "--- the shim in a stand-in NfcService"
rm -rf /tmp/patchman-nfc
LD_PRELOAD=/t/libpm_nfcemu.so ./tst_nfcemu_device NfcService
rm -rf /tmp/patchman-nfc
LD_PRELOAD=/t/libpm_nfcemu.so ./tst_nfcemu_device OtherService | sed 's/stays inert/stays inert in another service/'
rm -rf /tmp/patchman-nfc
: >/data/sony-peq/runtime/nfcemu-off
LD_PRELOAD=/t/libpm_nfcemu.so ./tst_nfcemu_device NfcService off | sed 's/stays inert/stays inert with nfcemu-off/'
rm -f /data/sony-peq/runtime/nfcemu-off
grep -q 'registered 0101112233445566' /tmp/patchman-log/nfcemu.log || fail "the shim's log: $(cat /tmp/patchman-log/nfcemu.log)"
pass "the shim's log in /tmp/patchman-log"

echo "--- pmnfc"
./pmnfc selftest | grep -q PASS || fail selftest
pass "pmnfc selftest on the player's glibc"
rm -rf /tmp/patchman-nfc
printf 'type=felica\r\nidm=0101112233445566\r\n' >/cards/Lite.txt
printf 'idm=0101A1B2C3D4E5F6\nsystem=0003\n' >"/cards/My card.txt"
printf 'x' >/cards/._Lite.txt
./pmnfc serve /cards >/tmp/serve.log 2>&1 &
S=$!
state() { cat /tmp/patchman-nfc/ui/state.json 2>/dev/null || true; }
wait_for() {
    i=0
    while [ $i -lt 100 ]; do state | grep -qF -- "$2" && { pass "$1"; return 0; }; sleep 0.05; i=$((i + 1)); done
    fail "$1: $(state)"
}
wait_for "serve on the default paths, cards via readdir64" '"cards":[{"name":"Lite","type":"felica","id":"0101112233445566"},{"name":"My card","type":"felica","id":"0101A1B2C3D4E5F6"}]'
[ "$(stat -c %a /tmp/patchman-nfc/shim)" = 1777 ] || fail "shim directory mode"
pass "the shim directory is 1777"
./pmnfc serve /cards | grep -q 'already running' || fail "a second serve ran"
pass "a second serve sees the first and leaves"
printf 'emulate Lite' >/tmp/patchman-nfc/ui/cmd.0
i=0; while [ ! -f /tmp/patchman-nfc/ui/active ] && [ $i -lt 100 ]; do sleep 0.05; i=$((i + 1)); done
grep -q '^name=Lite$' /tmp/patchman-nfc/ui/active || fail "active"
pass "inotify: the panel's command is taken at once"
printf 'nfc=on\ncard=0101112233445566\nerror=\n' >/tmp/patchman-nfc/shim/.s && mv /tmp/patchman-nfc/shim/.s /tmp/patchman-nfc/shim/status
wait_for "the shim's status is taken at once: emulating" '"nfc":"emulating","active":"Lite"'
printf 'stop' >/tmp/patchman-nfc/ui/cmd.1
wait_for "stop" '"nfc":"idle","active":""'
kill $S
echo PASS
EOF
docker run --rm --platform linux/arm/v7 -v "$OUT:/t:ro" -v "$SYSROOT:/devlib:ro" "$IMAGE" sh /t/inside.sh
