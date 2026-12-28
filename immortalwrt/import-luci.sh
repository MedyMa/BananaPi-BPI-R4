#!/bin/bash
# Run from the OpenWrt source root. Import one consistent snapshot per build.
set -euo pipefail
[[ -f include/package.mk && -d package/community ]] || {
    echo "Expected the OpenWrt source root" >&2
    exit 1
}

packages=(luci-app-fan luci-app-sfp-status luci-app-adguardhome
          luci-app-modemband luci-app-traffic rpcd-mod-router-status)
community=package/community/package/openwrt-packages
dest=$community
case ${1:-} in
    stock) ;;
    vendor|mtk|clean-mtk-feeds)
        packages+=(luci-app-unifi luci-app-turboacc-mtk luci-app-hqos-mtk)
        ;;
    *) echo "Unknown LuCI import profile" >&2; exit 1 ;;
esac

clean_feeds() {
    local pkg
    for pkg in "${packages[@]}"; do
        rm -rf -- "feeds/luci/applications/$pkg" "package/feeds/luci/$pkg"
    done
}

# The MTK feed install may recreate links for packages supplied by this tree.
if [[ $1 == clean-mtk-feeds ]]; then
    clean_feeds
    exit 0
fi

revision=${LUCI_REVISION:-}
if [[ -n $revision && ! $revision =~ ^[0-9a-f]{40}$ ]]; then
    echo "LUCI_REVISION must be a full commit ID" >&2
    exit 1
fi
tmp=$(mktemp -d ./.luci-import.XXXXXXXX)
trap 'rm -rf -- "$tmp"' EXIT
git init -q "$tmp"
git -C "$tmp" fetch --no-tags --depth=1 https://github.com/MedyMa/luci-app.git "${revision:-refs/heads/main}"
sha=$(git -C "$tmp" rev-parse --verify 'FETCH_HEAD^{commit}')
[[ -z $revision || $sha == "$revision" ]] || exit 1
paths=()
for pkg in "${packages[@]}"; do
    paths+=("Luci-app/$pkg")
done
git -C "$tmp" checkout -q "$sha" -- "${paths[@]}"

# Validate the complete selection before replacing any pre-existing package.
for pkg in "${packages[@]}"; do
    [[ -f "$tmp/Luci-app/$pkg/Makefile" ]] || {
        echo "MedyMa package missing: $pkg" >&2
        exit 1
    }
done
[[ -f "$tmp/Luci-app/rpcd-mod-router-status/root/etc/init.d/router-status" ]] || {
    echo "Independent router status package is incomplete" >&2
    exit 1
}

if [[ $1 == mtk ]]; then
    dest=package/openwrt-packages
    clean_feeds
fi
mkdir -p "$dest"
for pkg in "${packages[@]}"; do
    if [[ $1 == mtk ]]; then
        rm -rf -- "package/mtk/applications/$pkg" "$community/$pkg"
    fi
    rm -rf -- "$dest/$pkg"
    mv -- "$tmp/Luci-app/$pkg" "$dest/$pkg"
done
printf 'MedyMa LuCI source: %s\n' "$sha"
if [[ -n ${GITHUB_ENV:-} ]]; then
    printf 'MEDYMA_LUCI_SHA=%s\n' "$sha" >> "$GITHUB_ENV"
fi
