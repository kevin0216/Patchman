#!/usr/bin/env bash
# check-symbols.sh OUT KSYMTAB: every module symbol has a provider
set -euo pipefail
export LC_ALL=C   # comm needs both lists in the same byte order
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
