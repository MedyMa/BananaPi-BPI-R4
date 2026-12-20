#!/bin/bash

sed -i 's/192.168.6.1/192.168.2.1/g' package/base-files/files/bin/config_generate

if [ -f package/base-files/files/etc/shadow ]; then
  sed -i -E 's#^root:[^:]*:#root::#' package/base-files/files/etc/shadow
fi

if ! grep -q '_FORTIFY_SOURCE=0' package/libs/mbedtls/Makefile; then
  if grep -q 'TARGET_CFLAGS := \$(filter-out -O%' package/libs/mbedtls/Makefile; then
    sed -i '/TARGET_CFLAGS := \$(filter-out -O%/a TARGET_CFLAGS += -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0' package/libs/mbedtls/Makefile
  else
    echo 'TARGET_CFLAGS += -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0' >> package/libs/mbedtls/Makefile
  fi
fi

# Check the resolved package selection for the private BE14 image.
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
make defconfig && bash "$script_dir/diy-mtk.sh" --verify-wext .config || exit 1
cpu="$script_dir/../patches/feeds/luci/1018-luci-r4-cpuinfo.patch"
if ! git apply --reverse --check "$cpu" >/dev/null 2>&1; then
    git apply "$cpu" || exit 1
fi
station_patches=("$script_dir/../patches/feeds/luci/1030-mtwifi-overview-station-host-24.10.patch" "$script_dir/../patches/feeds/luci/1031-mtwifi-wireless-station-hints.patch")
if ! git apply --reverse --check "${station_patches[@]}" 2>/dev/null; then
  git apply "${station_patches[@]}" || exit 1
fi
