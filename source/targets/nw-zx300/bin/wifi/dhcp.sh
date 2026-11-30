#!/bin/sh
# udhcpc event script: apply the lease to the interface, record the DNS servers.
# (Cinder's wifi/device/dhcp.sh, with busybox found where the ZX300 keeps it.)
# shellcheck disable=SC2154  # udhcpc sets interface, ip, subnet, router and dns
BB="$(command -v busybox 2>/dev/null || echo /xbin/busybox)"
case "$1" in
  bound|renew)
    "$BB" ifconfig "$interface" "$ip" netmask "${subnet:-255.255.255.0}" up
    if [ -n "$router" ]; then
      while "$BB" route del default dev "$interface" 2>/dev/null; do :; done
      for r in $router; do "$BB" route add default gw "$r" dev "$interface"; break; done
    fi
    echo "$dns" > "${WIFI_RUN:-/tmp/zx300-wifi}/dns"
    # World-readable: Patchman runs as uid 100 and must be able to read the DNS servers.
    R="${WIFI_RESOLV:-/tmp/resolv.conf}"
    for d in $dns; do echo "nameserver $d"; done > "$R.new"
    chmod 644 "$R.new" && mv "$R.new" "$R"
    echo "lease: ip=$ip router=$router dns=$dns"
    ;;
  deconfig) "$BB" ifconfig "$interface" 0.0.0.0 ;;
esac
