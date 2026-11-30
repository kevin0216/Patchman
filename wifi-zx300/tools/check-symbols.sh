#!/usr/bin/env bash
# check-symbols.sh OUT KSYMTAB — before loading anything on the player: does every symbol each module
# needs come from the running kernel (or a module already loaded) or from a module earlier in the
# load order? KSYMTAB is the player's exported-symbol list, made on the player as root with
#   grep ' __ksymtab_' /proc/kallsyms | sed 's/.* __ksymtab_//; s/[[:space:]].*//' | sort -u
# (taken over ADB, then pulled). A missing symbol would only make insmod refuse the module, but
# this finds it without touching the player and names which module it is.
set -euo pipefail
export LC_ALL=C   # comm needs both lists in the same (byte) order
OUT="$1" KS="$2"
avail="$(mktemp)"; trap 'rm -f "$avail"' EXIT
sort -u "$KS" >"$avail"
rc=0
for m in compat cfg80211 mtk_wmt_wifi_soc wlan_mt; do
    missing="$(comm -23 <(sort -u "$OUT/$m.undef") "$avail" || true)"
    if [ -n "$missing" ]; then
        echo "$m: $(echo "$missing" | wc -l | tr -d ' ') symbol(s) not exported:"; echo "$missing" | sed 's/^/  /'; rc=1
    else
        echo "$m: all $(wc -l <"$OUT/$m.undef" | tr -d ' ') imported symbols available"
    fi
    sort -u "$avail" "$OUT/$m.exports" -o "$avail"
done
exit $rc
