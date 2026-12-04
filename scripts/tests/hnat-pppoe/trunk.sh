#!/bin/sh
# Exercise Linux PPPoE, VLAN and QinQ in isolated network namespaces.
set -eu
peer=$1
tmp=$(mktemp -d)
r=r4-$$
ac=ac-$$
lan=lan-$$
pids=
capture=
cleanup() {
	for pid in $capture $pids; do kill "$pid" 2>/dev/null || :; done
	for pid in $capture $pids; do wait "$pid" 2>/dev/null || :; done
	for ns in "$r" "$ac" "$lan"; do ip netns del "$ns" 2>/dev/null || :; done
	rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
for ns in "$r" "$ac" "$lan"; do
	ip netns add "$ns"
	ip -n "$ns" link set lo up
done
node=/dev/ppp
if [ ! -c "$node" ]; then node="$tmp/ppp"; mknod "$node" c 108 0; fi
ip -n "$r" link add trunk type veth peer name wire
ip -n "$r" link set trunk address 02:00:00:00:00:01 up
ip -n "$r" link set wire address 02:00:00:00:00:02 up
for side in trunk wire; do
	ip -n "$r" link add link "$side" name "${side}l" type vlan id 10
	ip -n "$r" link add link "$side" name "${side}a" type vlan id 20
	ip -n "$r" link add link "$side" name "${side}s" type vlan protocol 802.1ad id 100
	ip -n "$r" link set "${side}s" up
	ip -n "$r" link add link "${side}s" name "${side}b" type vlan id 20
done
ip -n "$r" link set wirel netns "$lan"
for line in a b; do
	ip -n "$r" link set "wire$line" netns "$ac"
	ip -n "$ac" link set "wire$line" up
	ip -n "$r" link set "trunk$line" up
done
ip -n "$r" link add brlan type bridge
ip -n "$r" link set trunkl master brlan
ip -n "$r" link set trunkl up
ip -n "$r" link set brlan up
ip -n "$r" addr add 198.18.10.1/24 dev brlan
ip -n "$r" -6 addr add fd0a::1/64 dev brlan nodad
ip -n "$lan" link set wirel up
ip -n "$lan" addr add 198.18.10.2/24 dev wirel
ip -n "$lan" -6 addr add fd0a::2/64 dev wirel nodad
ip -n "$lan" route add default via 198.18.10.1
ip -n "$lan" -6 route add default via fd0a::1
ip netns exec "$r" sysctl -qw net.ipv4.ip_forward=1
ip netns exec "$r" sysctl -qw net.ipv6.conf.all.forwarding=1
await_ready() {
	i=0
	while [ ! -e "$1" ]; do
		kill -0 "$2" 2>/dev/null || { wait "$2"; return 1; }
		i=$((i + 1)); [ "$i" -lt 15 ] || return 1
		sleep 1
	done
}
for unit in 0 1; do
	if [ "$unit" = 0 ]; then line=a; octet=20; prefix=fd14; else line=b; octet=21; prefix=fd15; fi
	ip netns exec "$r" "$peer" hold "trunk$line" "$unit" 31 02:00:00:00:00:02 "$tmp/r$unit" "$node" &
	pid=$!; pids="$pids $pid"; [ "$unit" != 0 ] || primary=$pid
	await_ready "$tmp/r$unit" "$pid"
	ip netns exec "$ac" "$peer" hold "wire$line" "$unit" 31 02:00:00:00:00:01 "$tmp/ac$unit" "$node" &
	pid=$!; pids="$pids $pid"; await_ready "$tmp/ac$unit" "$pid"
	for ns in "$r" "$ac"; do
		if [ "$ns" = "$r" ]; then localid=1; remoteid=2; else localid=2; remoteid=1; fi
		ip -n "$ns" link set "ppp$unit" up
		ip -n "$ns" addr add "198.18.$octet.$localid" peer "198.18.$octet.$remoteid" dev "ppp$unit"
		ip -n "$ns" -6 addr add "$prefix::$localid/64" dev "ppp$unit" nodad
	done
done
ip netns exec "$r" "$peer" observe trunk "$tmp/capture" &
capture=$!; await_ready "$tmp/capture" "$capture"
check_line() {
	ip -n "$ac" route replace 198.18.10.0/24 dev "ppp$1"
	ip -n "$ac" -6 route replace fd0a::/64 dev "ppp$1"
	ip netns exec "$lan" ping -c 2 -W 3 "198.18.$2.2"
	ip netns exec "$lan" ping -6 -c 2 -W 3 "$3::2"
}
check_line 0 20 fd14
check_line 1 21 fd15
wait "$capture"
capture=
kill -USR1 "$primary"
await_ready "$tmp/r0.detached" "$primary"
check_line 1 21 fd15
kill -USR2 "$primary"
await_ready "$tmp/r0.reconnected" "$primary"
check_line 0 20 fd14
printf '%s\n' 'PASS PPPoE channel reattached on the same unit and SID; the other session passed IPv4 and IPv6 while the first was down'
