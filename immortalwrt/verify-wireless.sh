#!/usr/bin/env bash
# Run from the OpenWrt build tree after package installation and rootfs preparation.
set -euo pipefail

fail() {
    echo "WEXT rootfs check failed: $*" >&2
    exit 1
}

[[ -s .config ]] || fail "missing resolved configuration"
shopt -s nullglob
roots=(build_dir/target-*/root-mediatek)
(( ${#roots[@]} == 1 )) || fail "expected one prepared MediaTek rootfs"
root=${roots[0]}
[[ -s "$root/usr/share/licenses/mt_hwifi/BE14000-20261209" ]] || fail "missing firmware license"
(cd "$root/lib/firmware" && sha256sum -c - <<EOF
68917ec811d4636ea3ebefff2655545b6cc60cd8b87a25397088bcc2a2611b8c  WIFI_MT7990_WACPU_RAM_CODE_1_1.bin
12ca9046b6afa250c6c765be1ac4c1a4e161e892a64d01b85712bea7016a51ed  WIFI_MT7990_PATCH_MCU_1_1_hdr.bin
656d1b7b1209e9cbeb4bbec98f8620110778099ad84e60ed6a8ad95874ac8cf6  WIFI_RAM_CODE_MT7990_1_1_TESTMODE.bin
59ce3f1e94b30310f02a4718ff7a0c9be9ea63192b06262af281a3223abe8f3a  WIFI_RAM_CODE_MT7990_1_1.bin
EOF
) || fail "mixed BE14000 firmware"

if grep -qx 'CONFIG_PACKAGE_mtwifi-scripts=y' .config; then
    # The alternate ucode profile does not install the WEXT agent.
    exit 0
fi

for item in etc/config/be14_ucg usr/lib/be14-ucg/agent.py usr/lib/be14-ucg/wireless.lua \
            usr/lib/be14-ucg/wlan.py usr/libexec/rpcd/luci.unifi usr/sbin/mtwifi-mlo-control; do
    [[ -s "$root/$item" ]] || fail "missing $item"
done

grep -Fq 'apply_mlo_policy' "$root/sbin/mtwifi_cfg" || fail "missing MLO profile writer"
grep -Fq 'eht_t2lm' "$root/lib/netifd/wireless/mtwifi.sh" || fail "missing netifd MLO options"
grep -Fq 'def link_details(' "$root/usr/lib/be14-ucg/native_collect.py" || fail "missing link detail binding"

grep -Fq 'def radio_policy(' "$root/usr/lib/be14-ucg/native_collect.py" || fail "missing AP policy binding"
for abi in BWP2 BMLA; do
    grep -Fq "$abi" "$root/usr/lib/be14-ucg/native_collect.py" || fail "missing $abi decoder"
done
grep -aFq 'be14_eml_diag_abi' "$root/usr/lib/be14-ucg/be14_collect.so" || fail "missing native EML diagnostics"
grep -Fq -- '--radio-policy' "$root/usr/bin/be14-ucg-status" || fail "missing AP policy command"
[[ -s "$root/usr/lib/be14-ucg/afc_review.py" ]] || fail "missing offline AFC reader"

[[ -s "$root/usr/lib/be14-ucg/afc_online.py" && -x "$root/etc/init.d/be14-afc" ]] || fail "missing AFC inquiry service"
[[ ! -e "$root/etc/be14-afc.json" ]] || fail "AFC provisioning must not be baked into firmware"

for item in S18be14-ucg-schedule S19mtwifi-mlo-recover S94dpdk-policy S95be14-ucg S96vlan-bridge; do
    link="$root/etc/rc.d/$item"
    [[ -L "$link" && -x "$link" && $(readlink "$link") == "../init.d/${item:3}" ]] ||
        fail "invalid startup link $item"
done

for item in /etc/config/wireless /etc/config/be14_ucg /etc/be14-ucg/state.json; do
    grep -Fxq "$item" "$root/lib/upgrade/keep.d/be14-ucg" || fail "missing backup entry $item"
done
grep -Fxq '/etc/mtwifi-cfg/mlo-groups.json' "$root/lib/upgrade/keep.d/mtwifi-cfg" ||
    fail "missing local MLO backup entry"
echo 'Verified WEXT UniFi startup order and MLO backup entries in the prepared rootfs'

for item in etc/config/vlan_bridge usr/share/nftables.d/table-pre/91-vlan-bridge.nft \
            usr/share/nftables.d/chain-pre/{input,forward}/91-vlan-bridge.nft \
            usr/share/luci/menu.d/luci-app-unifi.json usr/share/rpcd/acl.d/luci-app-unifi.json \
            www/luci-static/resources/view/unifi/overview.js; do
    [[ -s "$root/$item" ]] || fail "missing $item"
done
for item in usr/libexec/vlan-bridge usr/libexec/vlan-bridge-prepare usr/libexec/vlan-bridge-fw4 usr/libexec/rpcd/luci.unifi; do
    [[ -s "$root/$item" && -x "$root/$item" ]] || fail "missing or non-executable $item"
done
for method in vlan_status vlan_prepare; do
    for item in www/luci-static/resources/view/unifi/overview.js usr/share/rpcd/acl.d/luci-app-unifi.json \
                usr/libexec/rpcd/luci.unifi usr/lib/be14-ucg/luci-vlan-bridge.sh; do
        grep -Fq "$method" "$root/$item" || fail "missing UniFi bridge operation $method in $item"
    done
done
for option in enabled passwall; do
    grep -Eq "^[[:space:]]*option[[:space:]]+$option[[:space:]]+'0'[[:space:]]*$" "$root/etc/config/vlan_bridge" ||
        fail "VLAN bridge $option must default to off"
done
for item in etc/init.d/vlan-bridge etc/hotplug.d/iface/91-vlan-bridge usr/libexec/vlan-bridge-fw4; do
    grep -Fq '/usr/libexec/vlan-bridge' "$root/$item" || fail "missing controller call in $item"
done
for item in usr/libexec/vlan-bridge usr/libexec/vlan-bridge-prepare usr/libexec/vlan-bridge-common.sh usr/lib/be14-ucg/luci-vlan-bridge.sh \
            etc/init.d/vlan-bridge etc/hotplug.d/iface/91-vlan-bridge usr/libexec/vlan-bridge-fw4 usr/share/passwall/nftables.sh; do
    [[ -s "$root/$item" ]] || fail "missing $item"
    sh -n "$root/$item" || fail "invalid shell syntax in $item"
done
for event in before ready stopped refresh; do
    expected=1
    [[ "$event" != before ]] || expected=2
    [[ $(grep -Fc "/usr/libexec/vlan-bridge $event" "$root/usr/share/passwall/nftables.sh") == "$expected" ]] ||
        fail "expected $expected PassWall hook(s) for $event"
done
awk '
    /sysctl -w net.bridge.bridge-nf-call-iptables=0/ { four=NR }
    /sysctl -w net.bridge.bridge-nf-call-ip6tables=0/ { six=NR }
    /source \$APP_PATH\/nftables\.sh start$/ { start=NR; total++ }
    END { exit !(total==1 && four && six && four<start && six<start) }
' "$root/usr/share/passwall/app.sh" || fail 'incorrect PassWall nftables startup order'
echo 'Verified VLAN bridge service, LuCI, UniFi integration, fw4 includes and PassWall lifecycle hooks'
