#!/bin/sh
# run-roam-sim.sh — r43: wifid's roaming against a simulated wpa_supplicant (roam-sim.py), one Docker
# container per scenario, in parallel (about two minutes). Needs Docker and the image
# patchman-zx300-wifi-build:1 (wifi-zx300/build.sh makes it: Ubuntu 22.04 amd64 with gcc and python3).
# No device, no network (--network none). wifid.c is built for the container with its folders under
# /tmp; /sys/class/net is a bind-mounted folder with a wlan0 in it.
#
#   sh source/tests/zx300-wifid/run-roam-sim.sh [SCENARIO...]   (default: all of roam-sim.py's)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
NATIVE="$(cd "$HERE/../../targets/nw-zx300/native" && pwd)"
IMAGE=patchman-zx300-wifi-build:1
SCEN="${*:-move blackhole notjoined strong backoff bt5g stall away}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/zx300-roam.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/net/wlan0"
echo 7 >"$WORK/net/wlan0/ifindex"
docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "$IMAGE is missing: run wifi-zx300/build.sh userland once" >&2; exit 1; }
for s in $SCEN; do
    docker run --rm --network none --platform linux/amd64 -v "$NATIVE:/src:ro" -v "$HERE:/h:ro" \
        -v "$WORK/net:/sys/class/net:ro" "$IMAGE" sh -c \
        'gcc -std=gnu11 -O1 -Wall -Wextra -D_GNU_SOURCE -DDIR_="\"/tmp/simwifi\"" -DDATA="\"/tmp/simdata\"" \
             -DCONTENTS="\"/tmp/simcontents\"" -DBACKLIGHT="\"/tmp/simbacklight\"" \
             -DNETSTATE="\"/tmp/simnetstate.json\"" -DSEEK_FAST_S=8 -DSEEK_GROW=1 -o /tmp/wifid /src/wifid.c && python3 -I /h/roam-sim.py "$0" /tmp/wifid' "$s" \
        >"$WORK/$s.txt" 2>&1 &
done
wait
rc=0
for s in $SCEN; do
    cat "$WORK/$s.txt"
    tail -1 "$WORK/$s.txt" | grep -q '^ok - ' || rc=1
done
[ $rc = 0 ] && echo "ok - roam-sim: $(echo $SCEN | wc -w | tr -d ' ') scenarios" || echo "not ok - roam-sim"
exit $rc
