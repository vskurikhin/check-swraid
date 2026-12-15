#!/bin/sh
# Run in Ubuntu 26.04 with gcc or tcc, libc6-dev, libsnmp-dev,
# libsnmp-perl, snmp and snmpd.
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'if [ -n "${pid:-}" ]; then kill "$pid" || true; fi; rm -rf "$work"' EXIT
src=${SNMP_SWRAID_DIR:-../snmp-swraid}
cp "$src"/swRaidMIB*.c "$src"/swRaidMIB*.h "$work/"
# Shorten the cache lifetime only in the test build.
sed -i 's/^#define SWRAID_CACHE_TIMEOUT.*/#define SWRAID_CACHE_TIMEOUT 3/' "$work/swRaidMIB.h"
if command -v gcc >/dev/null; then
    cc="gcc -fPIC $(net-snmp-config --base-cflags)"
else
    cc="tcc -D_GNU_SOURCE"
    sed -i '/^config_require/d' "$work/swRaidMIB.h"
fi
(cd "$work" && $cc -shared -DPATH_MDSTAT="\"$work/mdstat\"" \
    swRaidMIB.c swRaidMIB_access.c -o swRaidPlugin.so)
root=.1.3.6.1.4.1.2021.13.18
entry=$root.1.1
query() {
    answer=$("$1" -v2c -On -Oe -r 0 -t 2 -c test "127.0.0.1:$port" "$2")
    echo "$answer"
    test "$answer" = "$3" || { cat "$work/log"; exit 1; }
}
check() {
    port=$1
    cat > "$work/agent.conf" <<CONF
agentaddress udp:127.0.0.1:$port
rocommunity test 127.0.0.1
dlmod swRaidMIB $work/swRaidPlugin.so
CONF
    snmpd -f -Lo -C -c "$work/agent.conf" > "$work/log" 2>&1 &
    pid=$!
    sleep 1
    kill -0 "$pid" || { cat "$work/log"; exit 1; }
    # No warm-up walk or client retry may hide an empty first response.
    if [ -s "$work/mdstat" ]; then
        query snmpgetnext "$entry" "$entry.1.1 = INTEGER: 1"
    else
        query snmpgetnext "$entry" "$root.100.0 = INTEGER: 0"
    fi
    rc=0
    result=$(perl check_swraid_libsnmp.pl -H "127.0.0.1:$port" -C test -t 3 -d) || rc=$?
    echo "$result"
    if [ "$port" = 1161 ]; then
        sed -i 's/md1/md9/;s/(W)/(F)/' "$work/mdstat"
        query snmpget "$root.100.0" "$root.100.0 = INTEGER: 0"
        sleep 4
        query snmpgetnext "$entry.2" "$entry.2.1 = STRING: \"md9\""
        query snmpget "$root.100.0" "$root.100.0 = INTEGER: 1"
        query snmpget "$root.101.0" "$root.101.0 = STRING: \"Failed RAID devices: md9 \""
        sed -i 's/md9/md1/;s/(F)/(W)/' "$work/mdstat"
    fi
    kill "$pid"
    wait "$pid" || true
    pid=
    test "$rc" = "$2" && test "$result" = "SWRAID $3" || exit 1
}
cat > "$work/mdstat" <<'DATA'
md1 : active raid1 sda3[2](W) nvme0n1p3[0]
md0 : active raid1 sda2[1] nvme0n1p2[0]
DATA
check 1161 0 'OK - md1=active, md0=active'
sed -i 's/md0 : active/md0 : inactive/' "$work/mdstat"
check 1162 1 'WARNING - md1=active, md0=inactive'
sed -i 's/(W)/(F)/' "$work/mdstat"
check 1163 2 'CRITICAL - md1=faulty, md0=inactive'
: > "$work/mdstat"
check 1164 1 'WARNING - empty RAID table'
cat > "$work/mdstat" <<'DATA'
md0 : active raid1 nvme1n1p2[1]
      1048512 blocks [2/1] [_U]
md1 : active raid1 nvme1n1p4[2]
      964848640 blocks super 1.2 [2/1] [_U]
DATA
check 1165 1 'WARNING - md0=degraded (RAID1, members=1), md1=degraded (RAID1, members=1)'
