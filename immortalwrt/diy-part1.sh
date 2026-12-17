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

_mosq_recipe=feeds/packages/net/mosquitto/Makefile
if [ -f "$_mosq_recipe" ] &&
    grep -qxF 'PKG_VERSION:=2.0.23' "$_mosq_recipe" &&
    grep -qxF 'PKG_HASH:=47d66fc98d9f8714bdc700dfe690dbe80c9fbe93c00a21b04dc61d00e1667b34' "$_mosq_recipe"; then
    sed -i \
        -e 's/^PKG_HASH:=47d66fc98d9f8714bdc700dfe690dbe80c9fbe93c00a21b04dc61d00e1667b34$/PKG_HASH:=dc815cbd9f27db2fa7fcb06390f7ec1d65b5300827f4c1c7402e62ce9cfd5660/' \
        -e 's/^PKG_RELEASE:=1$/PKG_RELEASE:=2/' "$_mosq_recipe" || exit 1
fi

rm -rf feeds/luci/themes/luci-theme-argon
rm -rf feeds/luci/applications/luci-app-argon-config
rm -rf feeds/luci/applications/luci-app-passwall
rm -rf feeds/luci/applications/luci-app-modemband
rm -rf feeds/packages/net/adguardhome
rm -rf feeds/packages/net/samba4
rm -rf feeds/packages/net/{xray-core,v2ray-geodata,sing-box,chinadns-ng,dns2socks,hysteria,ipt2socks,microsocks,naiveproxy,shadowsocks-libev,shadowsocks-rust,shadowsocksr-libev,simple-obfs,tcping,trojan-plus,tuic-client,v2ray-plugin,xray-plugin,geoview,shadow-tls}

mkdir -p package/community
pushd package/community
git clone --depth=1 -b dev https://github.com/fw876/helloworld
git clone --depth=1 -b main https://github.com/Openwrt-Passwall/openwrt-passwall-packages.git
git clone --depth=1 -b main https://github.com/Openwrt-Passwall/openwrt-passwall.git
git clone --depth=1 https://github.com/nikkinikki-org/OpenWrt-nikki
git clone --depth=1 https://github.com/1522042029/luci-app-socat
git clone --depth=1 https://github.com/jerrykuku/luci-theme-argon
git clone --depth=1 https://github.com/jerrykuku/luci-app-argon-config
merge_package https://github.com/kenzok8/jell jell/adguardhome
merge_package "-b master https://github.com/immortalwrt/packages" packages/net/samba4 ../../feeds/packages/net
merge_package https://github.com/MedyMa/luci-app luci-app/Luci-app/luci-app-fan
merge_package https://github.com/MedyMa/luci-app luci-app/Luci-app/luci-app-sfp-status
merge_package https://github.com/MedyMa/luci-app luci-app/Luci-app/luci-app-adguardhome
merge_package https://github.com/MedyMa/luci-app luci-app/Luci-app/luci-app-modemband
merge_package https://github.com/MedyMa/luci-app luci-app/Luci-app/luci-app-traffic
merge_package https://github.com/MedyMa/luci-app luci-app/Luci-app/rpcd-mod-router-status
if [ ! -f package/openwrt-packages/rpcd-mod-router-status/Makefile ] || \
   [ ! -f package/openwrt-packages/rpcd-mod-router-status/root/etc/init.d/router-status ]; then
    echo "Independent router status package was not fetched" >&2
    exit 1
fi
merge_package https://github.com/kenzok8/jell jell/wrtbwmon
merge_package "-b main https://github.com/linkease/ddnsto-openwrt-package" ddnsto-openwrt-package/ddnsto
merge_package "-b main https://github.com/linkease/ddnsto-openwrt-package" ddnsto-openwrt-package/luci-app-ddnsto
_ddnsto_recipe=package/openwrt-packages/ddnsto/Makefile
if grep -qxF 'PKG_SOURCE_DATE:=4.2.9' "$_ddnsto_recipe" &&
   grep -qF 'PKG_HASH:=fccde60849f3eb78d51dce2716ae3d886088a057bee5abef9176fd59fc159a95' "$_ddnsto_recipe"; then
    sed -i '/^else$/,/^endif$/s|^\([[:space:]]*PKG_SOURCE_URL:=\)https://fw0\.koolcenter\.com/binary/ddnsto/linux-binary/$|\1https://fw.koolcenter.com/binary/ddnsto/linux-binary/ https://fw0.koolcenter.com/binary/ddnsto/linux-binary/|' "$_ddnsto_recipe" || exit 1
fi
popd

sh "$GITHUB_WORKSPACE/scripts/fix-tuic-source.sh" || exit 1
sh "$GITHUB_WORKSPACE/scripts/fix-helloworld-hashes.sh" || exit 1
sh "$GITHUB_WORKSPACE/scripts/fix-helloworld-gn.sh" || exit 1

rm -rf feeds/packages/lang/golang
git clone --depth=1 https://github.com/sbwml/packages_lang_golang -b 27.x feeds/packages/lang/golang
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

patch_makefile_dep \
    package/boot/uboot-mediatek/patches/450-add-bpi-r4.patch \
    'CONFIG_BOOTDELAY=30' \
    'CONFIG_BOOTDELAY=10'

./scripts/feeds install -a

patch_dir="$GITHUB_WORKSPACE/patches/filogic/24.10"
bash "$GITHUB_WORKSPACE/scripts/apply-patches.sh" \
    "$patch_dir/1000-openwrt-24.10-luci-status-overview-wifi7-mlo.patch" \
    "$patch_dir/1004-openwrt-24.10-luci-wireless-combined.patch" \
    "$patch_dir/1002-openwrt-24.10-luci-status-overview-rate-mhz-hi.patch" \
    "$patch_dir/1003-openwrt-24.10-luci-wireless-mtk-mlo-ofdma-controls.patch"
