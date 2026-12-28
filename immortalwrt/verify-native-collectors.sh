#!/usr/bin/env bash
# Validate the actual target files, without running them on the build host.
set -euo pipefail
export LC_ALL=C
fail() {
    echo "Native collector check failed: $*" >&2
    exit 1
}
shopt -s nullglob
roots=(build_dir/target-*/root-mediatek)
(( ${#roots[@]} == 1 )) || fail "expected one prepared MediaTek rootfs"
root=${roots[0]}
[[ -s .config ]] || fail "missing resolved configuration"
selected() { grep -Fxq "CONFIG_PACKAGE_$1=y" .config; }
native() {
    local path header
    for path in "$@"; do
        [[ -s "$root/$path" ]] || fail "missing $path"
        [[ $path == *.so || -x "$root/$path" ]] || fail "not executable: $path"
        header=$(readelf -h "$root/$path") || fail "not an ELF file: $path"
        grep -Eq 'Machine:[[:space:]]+AArch64' <<<"$header" || fail "wrong architecture: $path"
    done
}

exports_required() {
    local path=$1 symbols symbol
    shift
    # OpenWrt sstrip removes section headers. Read the loader's dynamic symbol table.
    symbols=$(readelf --symbols --use-dynamic --wide "$root/$path") || fail "cannot read exports: $path"
    for symbol in "$@"; do
        grep -Eq "FUNC[[:space:]]+GLOBAL[[:space:]]+DEFAULT[[:space:]]+[0-9]+[[:space:]]+$symbol$" <<<"$symbols" ||
            fail "missing export $symbol in $path"
    done
}

if selected mtk-tops-accounting; then
    native usr/bin/mtk-tops-status usr/bin/mtk-npu-usage
fi
if selected luci-app-traffic; then
    native usr/share/traffic/{connections,observer,libtraffic.so,npu-cache}
    exports_required usr/share/traffic/libtraffic.so traffic_window traffic_bind traffic_project \
        traffic_ppe traffic_ppe_delta traffic_dnsmap traffic_dnsmasq traffic_adguard
    [[ ! -e "$root/usr/share/traffic/npu-cache.py" ]] || fail "obsolete NPU cache installed"
    [[ -s "$root/usr/share/traffic/traffic_native.py" ]] || fail "missing Traffic native bindings"
fi
if selected be14-ucg; then
    native usr/lib/be14-ucg/be14_collect.so
    exports_required usr/lib/be14-ucg/be14_collect.so be14_{peers,survey,signals,counters,devices,device_table,free_devices,system,loadavg,sensors,free_sensors,nl80211,airtime,activity_batch,radio_totals,link_details,policy}
    [[ -s "$root/usr/lib/be14-ucg/native_collect.py" ]] || fail "missing UniFi native bindings"
fi
if selected mtk-rate-history; then
    native usr/libexec/mtk-rate-history usr/libexec/mtk-rate-read
fi
if selected luci-app-dpdk; then
    native usr/libexec/luci-dpdk-ppe.so
    exports_required usr/libexec/luci-dpdk-ppe.so dpdk_ppe_{v1,reduce_v1,clients_v1}
fi
for app in dpdk eip197; do
    selected "luci-app-$app" || continue
    native "usr/libexec/rpcd/luci.$app" "usr/libexec/rpcd/luci.$app.rates"
    [[ ! -e "$root/usr/share/rpcd/ucode/luci.$app.rates" ]] || fail "duplicate $app rates object"
    [[ -x "$root/usr/libexec/luci.$app-control" ]] || fail "missing $app control helper"
done
echo "Verified native collectors for the selected packages"
