#!/system/bin/sh
# Usage: egress.sh check | clean
#   check  exits 0 when the rule mihomo takes the default network from is stale
#   clean  deletes stale rules
# A stale rule is one Android left behind for a removed interface (docs/decisions.md #12).

# Not busybox's ip, which boot scripts get by default: it prints every table as a number,
# while here a number means the table is missing from Android's rt_tables.
IP=/system/bin/ip

# Prints "<pref> <fwmark> <table>" for each rule of the kind sing-tun looks at.
default_rules() {
  $IP "$1" rule | sed -nE 's|^([0-9]+):.* fwmark ([^ ]+/0xffff) .*lookup ([^ ]+) *$|\1 \2 \3|p'
}

stale() {
  case "$1" in
  '' | *[!0-9]*) return 1 ;;
  esac
  v4=$($IP -4 route show table "$1") && v6=$($IP -6 route show table "$1") && [ -z "$v4$v6" ]
}

stale_tables() {
  { default_rules -4; default_rules -6; } | cut -d' ' -f3 | sort -u | while read -r table; do
    if stale "$table"; then echo "$table"; fi
  done
}

clean() {
  first=$(stale_tables)
  [ -n "$first" ] || return 0
  # netd adds a new network's rules just before registering its table, so look twice.
  sleep 1
  for table in $(stale_tables); do
    echo "$first" | grep -qx "$table" || continue
    for family in -4 -6; do
      default_rules $family | while read -r pref mark t; do
        [ "$t" = "$table" ] || continue
        $IP $family rule del pref "$pref" fwmark "$mark" table "$table" &&
          echo "removed stale routing rule $pref (table $table)"
      done
    done
  done
}

case "$1" in
check)
  # sing-tun lists IPv4 rules before IPv6 ones and uses the first.
  stale "$({ default_rules -4; default_rules -6; } | head -n 1 | cut -d' ' -f3)"
  ;;
clean) clean ;;
*)
  echo "usage: $0 check | clean" >&2
  exit 2
  ;;
esac
