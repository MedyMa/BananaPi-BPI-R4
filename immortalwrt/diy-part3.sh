#!/bin/bash

function merge_package(){
    repo=`echo $1 | rev | cut -d'/' -f 1 | rev`
    pkg=`echo $2 | rev | cut -d'/' -f 1 | rev`
    git clone --depth=1 --single-branch $1
    mkdir -p "${3:-package/openwrt-packages}"
    mv "$2" "${3:-package/openwrt-packages}/"
    rm -rf $repo
}

patch_makefile_dep() {
    local file_path="$1"
    local old_text="$2"
    local new_text="$3"
    local perl_status

    [ -f "$file_path" ] || return 0
    grep -qF "$old_text" "$file_path" || return 0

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
rm -rf package/mtk/applications/luci-app-turboacc-mtk
rm -rf package/mtk/applications/luci-app-hqos-mtk
rm -rf feeds/packages/net/adguardhome
rm -rf feeds/packages/net/samba4
rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" || exit 1
mkdir -p package/community
pushd package/community
git clone --depth=1 -b dev https://github.com/fw876/helloworld
git clone --depth=1 -b main https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git
git clone --depth=1 -b main https://github.com/Openwrt-Passwall/openwrt-passwall.git
bash "$script_dir/vlan-bridge-passwall.sh" || exit 1
git clone --depth=1 https://github.com/nikkinikki-org/OpenWrt-nikki
[ -f helloworld/mihomo/Makefile ] || exit 1
rm -rf OpenWrt-nikki/mihomo-alpha OpenWrt-nikki/mihomo-meta
[ -f OpenWrt-nikki/nikki/Makefile ] && perl -0pi -e 's/define Build\/Compile\r?\n\r?\nendef/define Build\/Compile\n\nendef\n\ndefine Build\/InstallDev\n\nendef/' OpenWrt-nikki/nikki/Makefile
git clone --depth=1 https://github.com/1522042029/luci-app-socat
git clone --depth=1 https://github.com/jerrykuku/luci-theme-argon
git clone --depth=1 https://github.com/jerrykuku/luci-app-argon-config
merge_package https://github.com/kenzok8/jell jell/adguardhome
merge_package "-b master https://github.com/immortalwrt/packages" packages/net/samba4 ../../feeds/packages/net
merge_package "-b main https://github.com/linkease/ddnsto-openwrt-package" ddnsto-openwrt-package/ddnsto
merge_package "-b main https://github.com/linkease/ddnsto-openwrt-package" ddnsto-openwrt-package/luci-app-ddnsto
git clone --depth=1 --single-branch --branch main https://github.com/MedyMa/luci-app.git luci-app || exit 1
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
mkdir -p package/openwrt-packages
for package in luci-app-fan luci-app-adguardhome luci-app-modemband luci-app-sfp-status \
    luci-app-turboacc-mtk luci-app-traffic luci-app-unifi luci-app-hqos-mtk rpcd-mod-router-status; do
    [ -f "luci-app/Luci-app/$package/Makefile" ] || {
        echo "MedyMa package missing: $package" >&2
        exit 1
    }
    mv "luci-app/Luci-app/$package" package/openwrt-packages/ || exit 1
done
rm -rf luci-app
if [ ! -f package/openwrt-packages/rpcd-mod-router-status/Makefile ] || \
   [ ! -f package/openwrt-packages/rpcd-mod-router-status/root/etc/init.d/router-status ]; then
    echo "Independent router status package was not fetched" >&2
    exit 1
fi
popd

overview_patch="$GITHUB_WORKSPACE/patches/feeds/luci/1032-argon-overview-poll-layout.patch"
if ! git apply --reverse --check "$overview_patch" >/dev/null 2>&1; then
    git apply "$overview_patch" || exit 1
fi
# Refresh Argon's module cache key after patching its overview script.
sh "$GITHUB_WORKSPACE/scripts/build-argon-styles.sh" package/community/luci-theme-argon || exit 1

sh "$GITHUB_WORKSPACE/scripts/fix-tuic-source.sh" || exit 1
sh "$GITHUB_WORKSPACE/scripts/fix-helloworld-hashes.sh" || exit 1
sh "$GITHUB_WORKSPACE/scripts/fix-helloworld-gn.sh" || exit 1

rm -rf feeds/packages/lang/golang
git clone https://github.com/sbwml/packages_lang_golang -b 27.x feeds/packages/lang/golang
rm -rf feeds/packages/net/mosdns
git clone https://github.com/sbwml/luci-app-mosdns -b v5 package/mosdns

[ -f package/kernel/aqr10g-phy-fw/Makefile ] || {
    echo 'MT7988 source AQR firmware recipe is missing' >&2
    exit 1
}

mkdir -p package/OpenClash
pushd package/OpenClash
git clone --depth=1  https://github.com/vernesong/OpenClash
git config core.sparsecheckout true
popd

sed -i 's|24.10-SNAPSHOT|24.10.6|g' include/version.mk
sed -i 's|24.10-SNAPSHOT|24.10.6|g' package/base-files/image-config.in

mkdir -p files/etc/uci-defaults
cat > files/etc/uci-defaults/99-fix-distfeeds <<'UCIEOF'
#!/bin/sh
FEEDCONF="/etc/opkg/distfeeds.conf"
BASE="https://downloads.immortalwrt.org/releases/24.10.6"
cat > "$FEEDCONF" <<EOF
src/gz immortalwrt_core ${BASE}/targets/mediatek/filogic/packages
src/gz immortalwrt_base ${BASE}/packages/aarch64_cortex-a53/base
src/gz immortalwrt_luci ${BASE}/packages/aarch64_cortex-a53/luci
src/gz immortalwrt_packages ${BASE}/packages/aarch64_cortex-a53/packages
src/gz immortalwrt_routing ${BASE}/packages/aarch64_cortex-a53/routing
src/gz immortalwrt_telephony ${BASE}/packages/aarch64_cortex-a53/telephony
EOF
UCIEOF
chmod +x files/etc/uci-defaults/99-fix-distfeeds

rm -rf feeds/luci
./scripts/feeds update luci
./scripts/feeds update -i packages

obfs_patch=package/community/helloworld/simple-obfs/patches/001-convert-arguments-of-isdigit-to-int.patch
if [ -s "$obfs_patch" ] && [ "$(tail -c 1 "$obfs_patch" | wc -l)" -eq 0 ]; then
    printf '\n' >> "$obfs_patch"
fi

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

# This source still references the old glibc compatibility package.
for recipe in package/{utils/busybox,network/services/dropbear,libs/libpcap,network/services/ppp,system/rpcd,network/services/uhttpd}/Makefile; do
    patch_makefile_dep "$recipe" '+USE_GLIBC:libcrypt-compat' '' || exit 1
done

# Use the R4 package's own helper and dependencies. An overlay would
# silently discard subsequent CPU reporting fixes in the firmware tree.
grep -qF 'policy0/cpuinfo_cur_freq' package/emortal/autocore/files/generic/cpuinfo &&
grep -qF '+TARGET_mediatek:coreutils-timeout' package/emortal/autocore/Makefile || exit 1

[ -f "$GITHUB_WORKSPACE/scripts/tempinfo" ] && \
	install -m 0755 "$GITHUB_WORKSPACE/scripts/tempinfo" package/emortal/autocore/files/arm/tempinfo

sh "$GITHUB_WORKSPACE/scripts/fix-mosquitto-source.sh" || exit 1
./scripts/feeds install -a

sed -i 's/ERROR_MESSAGE,WARNING: Applying padding in/MESSAGE,WARNING: Applying padding in/' package/Makefile

[ -f scripts/mt7988-apply-feed-patches.sh ] || {
    echo 'MT7988 source feed-patch entrypoint is missing' >&2
    exit 1
}
bash scripts/mt7988-apply-feed-patches.sh || exit $?
