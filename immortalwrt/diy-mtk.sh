#!/bin/bash
set -e

configure_wifi7() {
    local cfg="${1:-.config}" package symbol
    [ -f package/mtk/drivers/mt_wifi7/Makefile ] || {
        echo 'Vendor WiFi7 source is required for this configuration' >&2
        exit 1
    }
    [ -f package/mtk/drivers/mt_wifi_osal/Makefile ] || {
        echo 'Vendor WiFi OSAL source is required for this configuration' >&2
        exit 1
    }
    [ -r "$cfg" ] || { echo "Cannot read config: $cfg" >&2; exit 1; }
    for package in kmod-mt76-core kmod-mt76-connac kmod-mt7996e \
        kmod-mt7990-firmware kmod-mt7996-firmware kmod-mt7996-233-firmware \
        kmod-mt7996-firmware-common wifi-profile wifi-script \
        kmod-en_npu kmod-mt_wifi_cmn kmod-crypto-hw-safexcel \
        mtk-hqos luci-app-mtk-hqos mtkhnat_util ethswbox flowtable \
        netsys_dbg_util tops-tool; do
        symbol="CONFIG_PACKAGE_${package}"
        sed -i "/^${symbol}=/d; /^# ${symbol} is not set$/d" "$cfg"
        printf '# %s is not set\n' "$symbol" >> "$cfg"
    done
    for symbol in CONFIG_MTK_WIFI7_OSAL_SUPPORT CONFIG_PACKAGE_kmod-mt_wifi_osal; do
        sed -i "/^${symbol}=/d; /^# ${symbol} is not set$/d" "$cfg"
        printf '%s=y\n' "$symbol" >> "$cfg"
    done
    if grep -qx 'CONFIG_PACKAGE_mtwifi-scripts=y' "$cfg"; then
        [ -f package/mtk/applications/mtwifi-scripts/Makefile ] || {
            echo 'The selected source does not provide mtwifi-scripts' >&2
            exit 1
        }
        for package in vlan-bridge \
            be14-ucg luci-app-unifi luci-i18n-unifi-zh-cn mtwifi-dot1x mtwifi-cfg wifi-scripts luci-app-mtwifi-cfg \
            luci-i18n-mtwifi-cfg-zh-cn; do
            symbol="CONFIG_PACKAGE_${package}"
            sed -i "/^${symbol}=/d; /^# ${symbol} is not set$/d" "$cfg"
            printf '# %s is not set\n' "$symbol" >> "$cfg"
        done
    fi
    sed -i '/^CONFIG_EN_HWIFI_NPU_SUPPORT=/d; /^# CONFIG_EN_HWIFI_NPU_SUPPORT is not set$/d' "$cfg"
    printf '# CONFIG_EN_HWIFI_NPU_SUPPORT is not set\n' >> "$cfg"
    sed -i '/^CONFIG_KERNEL_NET_MEDIATEK_HNAT=/d; /^CONFIG_KERNEL_MEDIATEK_NETSYS_/d; /^# CONFIG_KERNEL_MEDIATEK_NETSYS_.* is not set$/d' "$cfg"
}

verify_ucode_wifi7() {
    local cfg="${1:-.config}" symbol
    [ -r "$cfg" ] || { echo "Cannot read config: $cfg" >&2; return 1; }
    for symbol in CONFIG_PACKAGE_mtwifi-scripts CONFIG_WIFI_SCRIPTS_UCODE \
        CONFIG_PACKAGE_kmod-mt_wifi7 CONFIG_PACKAGE_kmod-mt_hwifi \
        CONFIG_PACKAGE_kmod-mt_wifi_osal CONFIG_PACKAGE_kmod-cfg80211 \
        CONFIG_MTK_WIFI7_OSAL_SUPPORT CONFIG_MTK_WIFI7_CFG80211_SUPPORT \
        CONFIG_MTK_WIFI7_IWCOMMAND_CFG80211_SUPPORT \
        CONFIG_MTK_WIFI7_CFG80211_FULL_OPS_SUPPORT \
        CONFIG_MTK_WIFI7_LED_CONTROL_SUPPORT \
        CONFIG_MTK_WIFI7_HOSTAPD_MBSS_SUPPORT CONFIG_MTK_WIFI7_APCLI_SUPPLICANT_SUPPORT \
        CONFIG_MTK_WIFI_OSAL_CFG80211_SUPPORT CONFIG_MTK_HWIFI_FW_BE14000_20261209 \
        CONFIG_PACKAGE_wifi-dats CONFIG_PACKAGE_mwctl CONFIG_PACKAGE_iw \
        CONFIG_PACKAGE_wpad-openssl CONFIG_PACKAGE_hostapd-utils CONFIG_PACKAGE_wpa-cli \
        CONFIG_PACKAGE_rpcd-mod-iwinfo CONFIG_PACKAGE_luci-mod-network; do
        grep -qx "${symbol}=y" "$cfg" || {
            echo "Resolved ucode firmware configuration is missing ${symbol}=y" >&2
            return 1
        }
    done
    for symbol in CONFIG_PACKAGE_vlan-bridge \
        CONFIG_PACKAGE_be14-ucg CONFIG_PACKAGE_luci-app-unifi CONFIG_PACKAGE_luci-i18n-unifi-zh-cn \
        CONFIG_PACKAGE_mtwifi-dot1x CONFIG_PACKAGE_mtwifi-cfg CONFIG_PACKAGE_wifi-scripts \
        CONFIG_PACKAGE_luci-app-mtwifi-cfg CONFIG_PACKAGE_luci-i18n-mtwifi-cfg-zh-cn \
        CONFIG_PACKAGE_wifi-profile CONFIG_PACKAGE_wifi-script \
        CONFIG_PACKAGE_kmod-mt7996e CONFIG_PACKAGE_kmod-en_npu; do
        if grep -Eq "^${symbol}=[ym]$" "$cfg"; then
            echo "Conflicting wireless owner selected: ${symbol}" >&2
            return 1
        fi
    done
    echo '[DIY] verified: vendor OSAL/cfg80211, shared wpad and ucode management'
}

# Check the resolved BPI-R4 router image. The exclusive copy firmware
# and the separate HWIFI NPU owner must not take over WED on this image.
verify_r4_acceleration() {
    local cfg="$1" symbol
    grep -qx 'CONFIG_TARGET_mediatek_filogic_a73_DEVICE_bananapi_bpi-r4=y' "$cfg" || return 0
    for symbol in CONFIG_PACKAGE_kmod-pce CONFIG_PACKAGE_kmod-pce-autoload \
        CONFIG_PACKAGE_kmod-npu CONFIG_PACKAGE_kmod-npu-autoload \
        CONFIG_PACKAGE_kmod-npu-nf_hnat-autoload CONFIG_PACKAGE_npu-rebb-fw \
        CONFIG_MTK_NPU_24_10_TUNNEL_BACKEND CONFIG_MTK_NPU_REBB_SUPPORT CONFIG_MTK_NPU_HNAT \
        CONFIG_PACKAGE_kmod-warp CONFIG_MTK_HWIFI_WED_SUPPORT CONFIG_WED_HW_RRO_SUPPORT \
        CONFIG_MTK_WIFI7_WLAN_HOOK CONFIG_MTK_WIFI7_FAST_NAT_SUPPORT; do
        grep -Fxq "${symbol}=y" "$cfg" || {
            echo "Missing R4 acceleration dependency: $symbol" >&2
            return 1
        }
    done
    grep -Fxq 'CONFIG_WARP_VERSION="3"' "$cfg" &&
        grep -Fxq 'CONFIG_WARP_CHIPSET="mt7988"' "$cfg" &&
        grep -Eq '^CONFIG_MTK_WIFI7_WHNAT_SUPPORT=[ym]$' "$cfg" || {
            echo 'R4 requires MT7988 WARP V3 with Wi-Fi HNAT' >&2
            return 1
        }
    for symbol in CONFIG_KERNEL_MTK_WDMA_SHADOW CONFIG_PACKAGE_kmod-npu-unicast \
        CONFIG_EN_HWIFI_NPU_SUPPORT CONFIG_MTK_NPU_FLOW CONFIG_MTK_NPU_24_10_FLOW_BACKEND; do
        if grep -Eq "^${symbol}=[ym]$" "$cfg"; then
            echo "Conflicting R4 acceleration option: $symbol" >&2
            return 1
        fi
    done
    if grep -Fxq 'CONFIG_MTK_NPU_MIRROR_BUNDLE=y' "$cfg" &&
        grep -Eq '^CONFIG_MTK_NPU_SECURE_FW=[ym]$' "$cfg"; then
        echo 'R4 mirror firmware cannot be used with secure firmware' >&2
        return 1
    fi
    if grep -Fxq 'CONFIG_MTK_NPU_24_10_MCAST_BACKEND=y' "$cfg"; then
        grep -Fxq 'CONFIG_PACKAGE_kmod-npu-mcast=y' "$cfg" &&
            grep -Fxq 'CONFIG_MTK_NPU_MCAST=y' "$cfg" || {
                echo 'Incomplete R4 multicast backend' >&2
                return 1
            }
    fi
}

verify_wext_wifi7() {
    local cfg="$1" symbol
    [ -r "$cfg" ] || { echo "Cannot read config: $cfg" >&2; return 1; }
    for symbol in CONFIG_PACKAGE_kmod-mt7990 CONFIG_PACKAGE_kmod-mt7991 CONFIG_PACKAGE_kmod-mtk_wed \
        CONFIG_PACKAGE_luci-app-traffic CONFIG_PACKAGE_luci-app-dpdk CONFIG_PACKAGE_dpdk \
        CONFIG_PACKAGE_luci-app-eip197 CONFIG_PACKAGE_mtk-rate-history \
        CONFIG_PACKAGE_vlan-bridge \
        CONFIG_PACKAGE_kmod-br-netfilter CONFIG_PACKAGE_kmod-nft-bridge \
        CONFIG_PACKAGE_luci-app-passwall CONFIG_PACKAGE_luci-app-passwall_Nftables_Transparent_Proxy \
        CONFIG_PACKAGE_mtk-tops-accounting CONFIG_PACKAGE_kmod-npu-nf_hnat CONFIG_PACKAGE_kmod-mediatek_hnat \
        CONFIG_PACKAGE_be14-ucg CONFIG_PACKAGE_luci-app-unifi CONFIG_PACKAGE_luci-i18n-unifi-zh-cn \
        CONFIG_PACKAGE_mtwifi-dot1x CONFIG_PACKAGE_mtwifi-cfg CONFIG_PACKAGE_wifi-scripts \
        CONFIG_PACKAGE_wireless-tools CONFIG_PACKAGE_luci-app-mtwifi-cfg \
        CONFIG_PACKAGE_luci-i18n-mtwifi-cfg-zh-cn CONFIG_PACKAGE_luci-lib-uqr \
        CONFIG_PACKAGE_luci-mod-network CONFIG_PACKAGE_rpcd-mod-iwinfo \
        CONFIG_PACKAGE_wifi-dats CONFIG_PACKAGE_kmod-mt_wifi7 \
        CONFIG_PACKAGE_kmod-mt_hwifi CONFIG_PACKAGE_kmod-mt_wifi_osal \
        CONFIG_MTK_WIFI7_OSAL_SUPPORT CONFIG_MTK_WIFI7_LED_CONTROL_SUPPORT \
        CONFIG_MTK_HWIFI_FW_BE14000_20261209; do
        grep -qx "${symbol}=y" "$cfg" || {
            echo "Resolved WEXT firmware configuration is missing ${symbol}=y" >&2
            return 1
        }
    done
    for symbol in CONFIG_MTK_NPU_24_10_DPDK_BACKEND CONFIG_MTK_NPU_DPDK CONFIG_PACKAGE_kmod-npu-dpdk \
        CONFIG_PACKAGE_kmod-dpdk-uio CONFIG_PACKAGE_mtwifi-scripts CONFIG_WIFI_SCRIPTS_UCODE \
        CONFIG_MTK_WIFI7_CFG80211_SUPPORT CONFIG_MTK_WIFI_OSAL_CFG80211_SUPPORT \
        CONFIG_MTK_WIFI7_IWCOMMAND_CFG80211_SUPPORT CONFIG_MTK_WIFI7_CFG80211_FULL_OPS_SUPPORT \
        CONFIG_MTK_WIFI7_HOSTAPD_MBSS_SUPPORT CONFIG_MTK_WIFI7_APCLI_SUPPLICANT_SUPPORT \
        CONFIG_MTK_WIFI7_MAP_HOSTAPD_SUPPORT CONFIG_PACKAGE_wifi-profile CONFIG_PACKAGE_wifi-script \
        CONFIG_PACKAGE_kmod-mt_wifi_cmn CONFIG_PACKAGE_kmod-mt7996e CONFIG_PACKAGE_kmod-en_npu; do
        if grep -Eq "^${symbol}=[ym]$" "$cfg"; then
            echo "Conflicting WEXT firmware option: ${symbol}" >&2
            return 1
        fi
    done
    verify_r4_acceleration "$cfg" || return 1
    echo '[DIY] verified: vendor OSAL/WEXT, mtwifi-cfg and dedicated LuCI'
}

configure_luci() {
    local LC_ALL=C
    local build_root="${GITHUB_WORKSPACE:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)}"
    local patch_dir="$build_root/patches/feeds/luci"
    local cpu="$patch_dir/1018-luci-r4-cpuinfo.patch"
    local overview="$patch_dir/1019-luci-system-acceleration-row.patch"
    local index series
    local -a wireless=("$patch_dir"/102[0-9]-luci-mtwifi-*.patch)

    # 1019 changes the context of 1018. Reverse-check the pair as one series.
    [ -s "$cpu" ] && [ -s "$overview" ] || return 1
    series=$(cat "$cpu" "$overview") || return 1
    if ! git apply --reverse --check - <<<"$series" 2>/dev/null; then
        if git apply --reverse --check "$cpu" 2>/dev/null; then
            git apply "$overview" || return 1
        else
            git apply - <<<"$series" || return 1
        fi
        git apply --reverse --check - <<<"$series" || return 1
    fi
    local station_patches=("$patch_dir/1030-mtwifi-overview-station-host.patch" "$patch_dir/1031-mtwifi-wireless-station-hints.patch")
    if ! git apply --reverse --check "${station_patches[@]}" 2>/dev/null; then
        git apply "${station_patches[@]}" || return 1
    fi
    grep -qx 'CONFIG_PACKAGE_mtwifi-scripts=y' .config || return 0
    [ "${#wireless[@]}" -eq 10 ] || {
        echo 'Incomplete MTK wireless LuCI patch series' >&2
        return 1
    }

    # Reverse-check the complete prefix because the individual patches overlap.
    for ((index=${#wireless[@]}; index>0; index--)); do
        if git apply --reverse --check - < <(cat "${wireless[@]:0:index}") 2>/dev/null; then
            break
        fi
    done
    for ((; index<${#wireless[@]}; index++)); do
        if ! git apply --reverse --check "${wireless[index]}" >/dev/null 2>&1; then
            git apply "${wireless[index]}" || return 1
        fi
    done
    git apply --reverse --check - < <(cat "${wireless[@]}")
}

case "${1:-}" in
    --configure)
        configure_wifi7 "${2:-.config}"
        if [ "${2:-.config}" = '.config' ]; then
            verifier=verify_wext_wifi7
            if grep -qx 'CONFIG_PACKAGE_mtwifi-scripts=y' .config; then
                verifier=verify_ucode_wifi7
            fi
            make defconfig
            "$verifier" .config
            configure_luci
        fi
        exit ;;
    --verify-ucode) verify_ucode_wifi7 "${2:-.config}"; exit ;;
    --verify-wext) verify_wext_wifi7 "${2:-.config}"; exit ;;
    "") ;;
    *) echo "Unknown DIY mode: $1" >&2; exit 2 ;;
esac

_mtk_source_root="$PWD"
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || exit 1

merge_package(){
    local repo_url="$1" package_path="$2" branch="${3:-}" repo
    repo="${repo_url##*/}"
    repo="${repo%.git}"
    if [ -n "$branch" ]; then
        git clone --depth=1 --single-branch --branch "$branch" -- "$repo_url" "$repo"
    else
        git clone --depth=1 --single-branch -- "$repo_url" "$repo"
    fi
    mkdir -p "$_mtk_source_root/package/openwrt-packages"
    mv "$package_path" "$_mtk_source_root/package/openwrt-packages/"
    rm -rf -- "$repo"
}

patch_makefile_dep() {
    local file_path="$1"
    local old_text="$2"
    local new_text="$3"
    local perl_status

    [ -f "$file_path" ] || return 0
    grep -qzF "$old_text" "$file_path" || return 0

    PATCH_OLD_TEXT="$old_text" PATCH_NEW_TEXT="$new_text" \
        perl -0pi -e 'BEGIN { $old = $ENV{"PATCH_OLD_TEXT"}; $new = $ENV{"PATCH_NEW_TEXT"}; }
            $count = s/\Q$old\E/$new/g;
            END { exit($count > 0 ? 0 : 2); }' "$file_path"
    perl_status=$?

    [ "$perl_status" -eq 0 ] || {
        echo "Failed to apply literal patch to $file_path" >&2
        return "$perl_status"
    }
}

rm -rf feeds/luci/themes/luci-theme-argon
rm -rf feeds/luci/applications/luci-app-argon-config
rm -rf feeds/luci/applications/luci-app-passwall
rm -rf feeds/luci/applications/luci-app-modemband
rm -rf feeds/luci/applications/luci-app-adguardhome
rm -rf package/feeds/luci/luci-app-adguardhome
rm -rf package/mtk/applications/luci-app-adguardhome
rm -rf package/mtk/applications/luci-app-turboacc-mtk
rm -rf feeds/packages/net/adguardhome
rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}

mkdir -p package/community
pushd package/community
git clone --depth=1 -b dev https://github.com/fw876/helloworld
git clone --depth=1 -b main https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git
git clone --depth=1 -b main https://github.com/Openwrt-Passwall/openwrt-passwall.git
bash "$script_dir/vlan-bridge-passwall.sh" || exit 1
git clone --depth=1 https://github.com/nikkinikki-org/OpenWrt-nikki
[ -f helloworld/mihomo/Makefile ] || exit 1
rm -rf OpenWrt-nikki/mihomo-alpha OpenWrt-nikki/mihomo-meta
git clone --depth=1 https://github.com/1522042029/luci-app-socat
git clone --depth=1 https://github.com/jerrykuku/luci-theme-argon
git clone --depth=1 https://github.com/jerrykuku/luci-app-argon-config
rm -rf -- "$_mtk_source_root/package/community/package/openwrt-packages/adguardhome"
rm -rf -- "$_mtk_source_root/package/openwrt-packages/adguardhome"
merge_package https://github.com/kenzok8/jell jell/adguardhome
git clone --depth=1 --single-branch --branch main https://github.com/MedyMa/luci-app.git luci-app
if [[ -n "${LUCI_REVISION:-}" ]]; then
    [[ "$LUCI_REVISION" =~ ^[0-9a-f]{40}$ ]] || exit 1
    git -C luci-app fetch --depth=1 origin "$LUCI_REVISION" || exit 1
    git -C luci-app checkout --detach "$LUCI_REVISION" || exit 1
fi
_luci_sha=$(git -C luci-app rev-parse --verify 'HEAD^{commit}') || exit 1
[[ "$_luci_sha" =~ ^[0-9a-f]{40}$ && ( -z "${LUCI_REVISION:-}" || "$_luci_sha" == "$LUCI_REVISION" ) ]] || exit 1
printf 'MedyMa LuCI source: %s\n' "$_luci_sha"
if [[ -n "${GITHUB_ENV:-}" ]]; then
    printf 'MEDYMA_LUCI_SHA=%s\n' "$_luci_sha" >> "$GITHUB_ENV" || exit 1
fi
mkdir -p "$_mtk_source_root/package/openwrt-packages"
mtk_luci_packages=(
    luci-app-fan luci-app-sfp-status luci-app-adguardhome luci-app-unifi
    luci-app-modemband luci-app-turboacc-mtk luci-app-traffic luci-app-hqos-mtk rpcd-mod-router-status
)
for package in "${mtk_luci_packages[@]}"; do
    [ -f "luci-app/Luci-app/$package/Makefile" ] || {
        echo "MedyMa package missing: $package" >&2
        exit 1
    }
    rm -rf -- "$_mtk_source_root/package/mtk/applications/$package"
    rm -rf -- "$_mtk_source_root/feeds/luci/applications/$package" \
        "$_mtk_source_root/package/feeds/luci/$package"
    rm -rf -- "$_mtk_source_root/package/community/package/openwrt-packages/$package"
    rm -rf -- "$_mtk_source_root/package/openwrt-packages/$package"
    mv "luci-app/Luci-app/$package" "$_mtk_source_root/package/openwrt-packages/"
done
rm -rf luci-app
if [ ! -f "$_mtk_source_root/package/openwrt-packages/rpcd-mod-router-status/Makefile" ] || \
   [ ! -f "$_mtk_source_root/package/openwrt-packages/rpcd-mod-router-status/root/etc/init.d/router-status" ]; then
    echo "Independent router status package was not fetched" >&2
    exit 1
fi
merge_package https://github.com/linkease/ddnsto-openwrt-package ddnsto-openwrt-package/ddnsto main
merge_package https://github.com/linkease/ddnsto-openwrt-package ddnsto-openwrt-package/luci-app-ddnsto main
popd

sh "$GITHUB_WORKSPACE/scripts/fix-tuic-source.sh" || exit 1
sh "$GITHUB_WORKSPACE/scripts/fix-helloworld-hashes.sh" || exit 1
sh "$GITHUB_WORKSPACE/scripts/fix-helloworld-gn.sh" || exit 1

_go_values="feeds/packages/lang/golang/golang-values.mk"
_go_feed_default="$(sed -n 's/^GO_DEFAULT_VERSION:=[[:space:]]*//p' "$_go_values" 2>/dev/null)"
_go_default="$_go_feed_default"
case "$_go_default" in
    1.[0-9]|1.1[0-9]|1.2[0-6]) _go_default=1.27 ;;
esac
case "$_go_default" in
    ''|*[!0-9.]*)
        echo 'The 25.12 packages feed must provide its native versioned Go helpers' >&2
        exit 1
        ;;
esac
_go_recipe="feeds/packages/lang/golang/golang$_go_default/Makefile"
if ! grep -qxF "PKG_NAME:=golang$_go_default" "$_go_recipe"; then
    echo "Missing native Go $_go_default toolchain in the packages feed" >&2
    exit 1
fi
if [ "$_go_default" != "$_go_feed_default" ]; then
    sed -i "s/^GO_DEFAULT_VERSION:=.*/GO_DEFAULT_VERSION:=$_go_default/" "$_go_values" || exit 1
fi
rm -rf feeds/packages/net/mosdns
git clone --depth=1 https://github.com/sbwml/luci-app-mosdns -b v5 package/mosdns

mkdir -p package/OpenClash
pushd package/OpenClash
git clone --depth=1 https://github.com/vernesong/OpenClash
popd

f=feeds/packages/utils/containerd/Makefile
if [ ! -f "$f" ]; then
    echo "[DIY] containerd Makefile missing: $f" >&2
elif ! grep -q 'checklinkname=0' "$f"; then
    awk -v ins="MAKE_FLAGS += EXTRA_LDFLAGS='-s -w -checklinkname=0'" '{print} /^Build\/Compile=/ {print ins}' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    echo "[DIY] containerd: -checklinkname=0 injected=$(grep -c 'checklinkname=0' "$f")"
fi

if ! grep -q '_FORTIFY_SOURCE=0' package/libs/mbedtls/Makefile; then
    if grep -q '\$(if \$(findstring cortex-a53,\$(CONFIG_CPU_TYPE)),-march=armv8-a)' package/libs/mbedtls/Makefile; then
        sed -i '/$(if $(findstring cortex-a53,$(CONFIG_CPU_TYPE)),-march=armv8-a)/a TARGET_CFLAGS += -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0' package/libs/mbedtls/Makefile
  else
    echo 'TARGET_CFLAGS += -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0' >> package/libs/mbedtls/Makefile
  fi
fi

rm -rf feeds/packages/net/onionshare-cli

if grep -q 'mkdir $(PKG_BUILD_DIR)/bin' feeds/packages/net/vpnc/Makefile 2>/dev/null; then
    sed -i '/mkdir $(PKG_BUILD_DIR)\/bin/s/mkdir /mkdir -p /' feeds/packages/net/vpnc/Makefile
fi

for recipe in package/mtk/drivers/mt_wifi7/Makefile package/mtk/drivers/mt_hwifi/Makefile; do
    [ -f "$recipe" ] || { echo "Required source recipe missing: $recipe" >&2; exit 1; }
done
# The workflow already fetched all feeds. Keep the local changes and only rebuild indexes.
./scripts/feeds update -i -a
for _luci_feed_patch in \
    "$GITHUB_WORKSPACE/patches/filogic/25.12/1004-luci-package-manager-apk-upload-untrusted-master.patch" \
    "$GITHUB_WORKSPACE/patches/filogic/25.12/1005-luci-dockerman-docker-menu.patch" \
    "$GITHUB_WORKSPACE/patches/filogic/25.12/1006-luci-argon-docker-menu-layout.patch" \
    "$GITHUB_WORKSPACE/patches/filogic/25.12/1007-luci-dhcpv4-hide-empty-identifiers.patch" \
    "$GITHUB_WORKSPACE/patches/filogic/25.12/1008-luci-package-manager-success-log.patch" \
    "$GITHUB_WORKSPACE/patches/filogic/25.12/1009-luci-package-manager-install-local-apk.patch" \
    "$GITHUB_WORKSPACE/patches/feeds/luci/1032-argon-overview-poll-layout.patch"; do
    if ! git apply --reverse --check "$_luci_feed_patch" >/dev/null 2>&1; then
        git apply --check "$_luci_feed_patch"
        git apply "$_luci_feed_patch"
    fi
done
sh "$GITHUB_WORKSPACE/scripts/build-argon-styles.sh" package/community/luci-theme-argon
if grep -q '^define Package/weechat-minimal$' feeds/packages/net/weechat/Makefile 2>/dev/null && \
    grep -qF ' +weechat ' feeds/luci/applications/luci-app-weechat/Makefile 2>/dev/null; then
    patch_makefile_dep feeds/luci/applications/luci-app-weechat/Makefile \
        ' +weechat ' ' +weechat-minimal '
    ./scripts/feeds update -i luci
fi
sh "$GITHUB_WORKSPACE/scripts/fix-mosquitto-source.sh" || exit 1
./scripts/feeds install -a
./scripts/feeds install c-ares udns
for package in "${mtk_luci_packages[@]}"; do
    rm -rf -- "feeds/luci/applications/$package" "package/feeds/luci/$package"
done
rm -rf feeds/packages/net/adguardhome package/feeds/packages/adguardhome
rm -rf feeds/packages/net/prosody feeds/packages/utils/telegraf
rm -rf package/feeds/packages/prosody package/feeds/packages/telegraf

for f in \
    package/base-files/files/etc/apk/repositories \
    package/base-files/files/etc/apk/repositories.d/* \
    package/utils/alpine-repositories/files/repositories; do
    [ -f "$f" ] && grep -q 'kiddin9' "$f" 2>/dev/null && sed -i '/kiddin9/d' "$f" 2>/dev/null || true
done

if [ ! -f package/libs/mbedtls/Makefile ]; then
  echo "WARNING: package/libs/mbedtls/Makefile not found" >&2
elif ! grep -q 'define Package/libmbedtls' package/libs/mbedtls/Makefile; then
  echo "WARNING: package/libs/mbedtls/Makefile does not define libmbedtls" >&2
fi

export GOEXPERIMENT=
export GOPROXY=https://proxy.golang.org,direct

_rust_makefile="feeds/packages/lang/rust/Makefile"
if [ -f "$_rust_makefile" ]; then
    if grep -qF -- '--set=llvm.download-ci-llvm=false' "$_rust_makefile"; then
        echo "[DIY] rust: llvm.download-ci-llvm already false"
    elif grep -qF -- '--set=llvm.download-ci-llvm=true' "$_rust_makefile"; then
        sed -i 's/--set=llvm\.download-ci-llvm=true/--set=llvm.download-ci-llvm=false/' "$_rust_makefile"
        grep -qF -- '--set=llvm.download-ci-llvm=false' "$_rust_makefile" || {
            echo 'Failed to disable Rust CI LLVM download' >&2
            exit 1
        }
        echo "[DIY] rust: llvm.download-ci-llvm=false (build LLVM from source)"
    else
        echo 'WARNING: rust Makefile has no llvm.download-ci-llvm flag' >&2
    fi
fi

patch_makefile_dep \
    package/boot/uboot-mediatek/patches/450-add-bpi-r4.patch \
    'CONFIG_BOOTDELAY=30' \
    'CONFIG_BOOTDELAY=10'

sed -i 's/192.168.6.1/192.168.2.1/g' package/base-files/files/bin/config_generate
