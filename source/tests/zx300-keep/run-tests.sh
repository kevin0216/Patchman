#!/bin/sh
# pmkeep with stand-in helpers (host build, short waits)
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$HERE/../../targets/nw-zx300/native/pmkeep.cpp"
T="$(mktemp -d "${TMPDIR:-/tmp}/pm-keep.XXXXXX")"
trap 'kill "$KEEP" 2>/dev/null || true; pkill -f "$T/bin/" 2>/dev/null || true; rm -rf "$T"' EXIT
KEEP=
N=0
ok() { N=$((N + 1)); echo "ok - $1"; }
no() { echo "not ok - $1"; exit 1; }
wait_for() { i=0; while ! eval "$1"; do i=$((i + 1)); [ $i -lt 100 ] || return 1; sleep 0.05; done; }

"${CXX:-c++}" -std=c++11 -Wall -Wextra -Werror -DPM_HOST -DKEEP_FIRST_MS=50 -DKEEP_LONGEST_MS=200 -DKEEP_STEADY_MS=60000 -o "$T/pmkeep" "$SRC"
mkdir -p "$T/bin" "$T/log"

###########
# Helpers #
###########
helper() { printf '#!/bin/sh\necho "$1" >> "%s/log/%s.starts"\n%s\n' "$T" "$1" "$2" > "$T/bin/$1"; sed -i.bak "s/echo \"\$1\"/echo \"arg=\$1\"/" "$T/bin/$1"; rm -f "$T/bin/$1.bak"; chmod 755 "$T/bin/$1"; }
helper steady 'echo hello; exec sleep 60'
helper done 'exit 0'
helper unset 'exit 3'
helper broken 'exit 1'
starts() { cat "$T/log/$1.starts" 2>/dev/null | wc -l | tr -d ' '; }

"$T/pmkeep" "$T/bin" "$T/log" "steady serve" done unset broken missing &
KEEP=$!
wait_for '[ "$(starts steady)" = 1 ]' || no "a helper starts"
grep -q '^arg=serve$' "$T/log/steady.starts" && wait_for 'grep -q hello "$T/log/steady.log"' && ok "started with its argument and log" || no "argument or log"

"$T/pmkeep" "$T/bin" "$T/log" steady && [ "$(starts steady)" = 1 ] && ok "one pmkeep only" || no "a second pmkeep"

############
# Restarts #
############
pid() { pgrep -P "$KEEP" -f 'sleep 60' | head -1; }
wait_for '[ -n "$(pid)" ]'
kill -KILL "$(pid)"
wait_for '[ "$(starts steady)" = 2 ]' && ok "killed: started again" || no "not started again"
grep -q '\[pmkeep\] steady ended (signal 9); starting it again' "$T/log/steady.log" && ok "said in its log" || no "nothing in its log"

wait_for 'grep -q "9 times in a row; not starting it again" "$T/log/broken.log"' && [ "$(starts broken)" = 9 ] && ok "always failing: left alone after 9 starts" || no "broken: $(starts broken) starts"
[ "$(starts done)" = 1 ] && [ "$(starts unset)" = 1 ] && ok "ended on purpose or not set up: not started again" || no "started again"

wait_for '[ -n "$(pid)" ]'
kill -TERM "$(pid)"
wait_for '! kill -0 "$KEEP" 2>/dev/null' && [ "$(starts steady)" = 2 ] && ok "asked to end: stays ended, and pmkeep with the last one" || no "after SIGTERM"
KEEP=
echo "# $N checks"
