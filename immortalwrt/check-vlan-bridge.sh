#!/usr/bin/env bash
# Run in the cloud build job using the service's generator and an isolated
# network namespace. Do not install rules in the runner's host namespace.
set -euo pipefail

fail() {
    echo "VLAN bridge check failed: $*" >&2
    exit 1
}

for package in vlan-bridge luci-app-unifi luci-i18n-unifi-zh-cn; do
    grep -Fxq "CONFIG_PACKAGE_${package}=y" .config || fail "missing $package in resolved config"
done
target=target/linux/mediatek
version=$(sed -n 's/^KERNEL_PATCHVER:=//p' "$target/Makefile")
header="$target/files-$version/drivers/net/ethernet/mediatek/mtk_hnat/hnat_vlan_bridge.h"
patch="$target/patches-$version/999999999999999999999999-mtk-hnat-29-vlan-bridge-policy.patch"
[[ -s "$header" && -s "$patch" ]] || fail "missing HNAT bridge policy for kernel $version"
grep -Fq '#include "hnat_vlan_bridge.h"' "$patch" || fail 'missing HNAT header integration'
grep -Fq 'debugfs_create_file("vlan_bridge_retire"' "$patch" || fail 'missing HNAT flow retirement'

src=package/mtk/applications/vlan-bridge/files
for file in vlan-bridge vlan-bridge-prepare vlan-bridge.init vlan-bridge.hotplug vlan-bridge-common.sh \
            vlan-bridge.defaults vlan-bridge.fw4; do
    sh -n "$src/$file"
done

# Load only the functions above the controller's lock and event dispatcher.
grep -q '^exec 9>' "$src/vlan-bridge" || fail 'cannot isolate controller functions'
source "$src/vlan-bridge-common.sh"
source <(sed '/^exec 9>/,$d' "$src/vlan-bridge")
uci() { echo "$dns"; }
nft() { cat; }

[[ $(printf '%s\n' 'meta mark set 0x00000001 comment "policy"' 'meta mark set 0x1' | policy_mark) == 0x1 ]] ||
    fail 'nft mark does not match iproute2 representation'
[[ $(printf '%s\n' 'ct mark set meta mark' 'meta mark set ct mark' | policy_mark) == '' ]] ||
    fail 'conntrack copy mistaken for policy mark'

br=br-guests
vid=407
tag="br-wan.$vid"
subnet=10.24.7.0/24
prefix6=2001:db8:7::/64
valid_network guests && valid_bridge "$br" && valid_vid "$vid" && valid_gateway 10.24.7.1 ||
    fail 'custom settings rejected'
valid_vid 2 && valid_vid 4094 || fail 'valid VLAN bounds rejected'
for invalid in 0 1 4095 020 '4 7'; do
    if valid_vid "$invalid"; then fail "invalid VID accepted: $invalid"; fi
done
for invalid in br-wan br-lan eth2 'br-wan.407' 'bridge-name-too-long'; do
    if valid_bridge "$invalid"; then fail "invalid bridge accepted: $invalid"; fi
done
for invalid in 10.24.7.0 10.24.7.255 127.0.0.1 224.0.0.1 10.999.7.1; do
    if valid_gateway "$invalid"; then fail "invalid gateway accepted: $invalid"; fi
done

fixture() {
    cat <<'NFT'
table inet passwall {
    chain dstnat { type nat hook prerouting priority -101; policy accept; }
    chain mangle_prerouting { type filter hook prerouting priority -151; policy accept; }
    chain PSW_DNS { udp dport 53 redirect to :1053; }
}
NFT
    echo 'table inet fw4 {'
    cat "$src/vlan-bridge-sets.nft"
    for chain in input forward; do
        echo "chain $chain { type filter hook $chain priority 0; policy drop;"
        cat "$src/vlan-bridge-$chain.nft"
        echo '}'
    done
    echo '}'
    if [[ "$mode" == direct ]]; then
        set_fw4 forward ''
        set_fw4 proxy ''
        set_fw4 addr ''
        return
    fi
    set_fw4 forward "$br"
    if [[ "$pw" == 1 ]]; then set_fw4 addr "$br"; fi
    guards
    # Exercise installation and replacement without optional address sets.
    render basic
    render basic
    if [[ -n "$mark" ]]; then set_fw4 proxy "$br"; fi
}
mac=02:00:00:00:00:02
gateway=02:00:00:00:00:01
# Exercise software fallback and tracked direct mode independently. Even
# with PassWall DNS enabled globally a direct bridge must not jump to it.
for mode in direct tracked unmarked v4-no-dns v4 dual; do
    mark= v6=0 dns=0 pw=1
    case "$mode" in
        direct|tracked) pw=0 dns=1 ;;
        v4-no-dns) mark=0x50005731 ;;
        v4) mark=0x50005731 dns=1 ;;
        dual) mark=0x50005731 dns=1 v6=1 ;;
    esac
    rules=$(fixture)
    [[ "$rules" == *vlan-bridge-forward* && "$rules" == *vlan-bridge-tproxy* ]]
    if [[ "$mode" == direct ]]; then
        [[ "$rules" != *'table bridge vlan_bridge'* && "$rules" != *'insert rule inet passwall'* ]]
        [[ "$rules" != *'add element inet fw4'* ]]
    else
        [[ "$rules" == *vlan-bridge-in* && "$rules" == *vlan-bridge-nat* ]]
        [[ "$rules" == *"ibrname != \"$br\""* && "$rules" == *"iifname \"$br\""* ]]
        [[ "$rules" == *"add element inet fw4 vlan_bridge_forward { \"$br\" }"* ]]
        if [[ "$pw" == 1 ]]; then
            [[ "$rules" == *"add element inet fw4 vlan_bridge_addr { \"$br\" }"* ]]
        else
            [[ "$rules" != *'add element inet fw4 vlan_bridge_addr'* ]]
        fi
    fi
    if [[ -n "$mark" ]]; then
        [[ "$rules" == *"iifname \"$tag\" "* ]]
        [[ "$rules" == *"ether daddr set $mac"* && "$rules" == *"ip saddr $subnet"* ]]
        [[ "$rules" == *"add element inet fw4 vlan_bridge_proxy { \"$br\" }"* ]]
    else
        [[ "$rules" != *'ether daddr set'* && "$rules" != *'add element inet fw4 vlan_bridge_proxy'* ]]
    fi
    if [[ "$pw" == 1 && "$dns" == 1 ]]; then
        [[ "$rules" == *'jump PSW_DNS'* ]]
    else
        [[ "$rules" != *'jump PSW_DNS'* ]]
    fi
    if [[ "$mode" == dual ]]; then
        [[ "$rules" == *"ip6 saddr $prefix6 ip6 daddr 2000::/3"* ]]
    else
        [[ "$rules" != *'ip6 saddr '* ]]
    fi
    sudo unshare --net nft --check --file - <<<"$rules"
    echo "Validated VLAN bridge nftables rules ($br, VID $vid, $mode)"
done
