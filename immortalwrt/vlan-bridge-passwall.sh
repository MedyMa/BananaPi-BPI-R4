#!/usr/bin/env bash
set -euo pipefail
# Keep PassWall's generated firewall snapshot and the VLAN guards together.
# Stop the build if the upstream lifecycle changes instead of shipping a
# bridge which silently bypasses the user's ACLs.
pw_nft=openwrt-passwall/luci-app-passwall/root/usr/share/passwall/nftables.sh
for anchor in 'start() {' 'stop() {' 'add_firewall_rule' 'gen_include' \
              'flush_include 2>/dev/null || :' '${MY_PATH} update_wan_sets'; do
    [[ $(sed 's/^[[:space:]]*//' "$pw_nft" | grep -Fxc "$anchor") == 1 ]] || {
        echo "Unsupported PassWall lifecycle at $anchor" >&2
        exit 1
    }
done
sed -i '
    /^[[:space:]]*add_firewall_rule$/i\	[ ! -x /usr/libexec/vlan-bridge ] || /usr/libexec/vlan-bridge before || echolog "Cannot suspend VLAN bridge policy"
    /^[[:space:]]*gen_include$/i\	[ ! -x /usr/libexec/vlan-bridge ] || /usr/libexec/vlan-bridge ready || echolog "VLAN bridge policy inactive"
    /^[[:space:]]*stop() {$/a\	[ ! -x /usr/libexec/vlan-bridge ] || /usr/libexec/vlan-bridge before || echolog "Cannot suspend VLAN bridge policy"
    /^[[:space:]]*flush_include 2>\/dev\/null || :$/a\	[ ! -x /usr/libexec/vlan-bridge ] || /usr/libexec/vlan-bridge stopped
    /^[[:space:]]*${MY_PATH} update_wan_sets$/a\		[ ! -x /usr/libexec/vlan-bridge ] || /usr/libexec/vlan-bridge refresh
' "$pw_nft" || exit 1
sh -n "$pw_nft" || exit 1

# nftables.sh is sourced before app.sh adjusts the global bridge sysctls.
# Move the existing sysctl block ahead of the nft start, preserving PassWall's
# save/restore logic and leaving the iptables backend's order unchanged.
pw_app=${pw_nft%/*}/app.sh
python3 - "$pw_app" <<'PYEND'
import sys
from pathlib import Path
p = Path(sys.argv[1])
s = p.read_text()
call = '\t[ -n "$USE_TABLES" ] && source $APP_PATH/${USE_TABLES}.sh start\n'
if s.count(call) != 1:
    sys.exit('Unsupported PassWall app startup')
start = s.index(call)
end = s.index('\n\tstart_crontab "$1"', start)
block = s[start:end]
if block.count('sysctl -w net.bridge.bridge-nf-call-') != 2 or 'bak_bridge_nf_ip6t' not in block:
    sys.exit('Unsupported PassWall bridge sysctls')
other = '\tif [ -n "$USE_TABLES" ] && [ "$USE_TABLES" != nftables ]; then\n\t\t' + call.split("&& ", 1)[1] + '\tfi\n'
ordered = block.replace(call, other).rstrip('\n') + '\n\t[ "$USE_TABLES" != nftables ] || source $APP_PATH/nftables.sh start\n'
s = s[:start] + ordered + s[end:]
p.write_text(s)
PYEND
sh -n "$pw_app"
