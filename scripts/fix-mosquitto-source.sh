#!/bin/sh
set -eu

recipe=feeds/packages/net/mosquitto/Makefile
[ -f "$recipe" ] || {
    echo "Missing Mosquitto feed recipe: $recipe" >&2
    exit 1
}

# Backport openwrt/packages b0e13ef9eb3d until the release feeds catch up.
old=47d66fc98d9f8714bdc700dfe690dbe80c9fbe93c00a21b04dc61d00e1667b34
fixed=dc815cbd9f27db2fa7fcb06390f7ec1d65b5300827f4c1c7402e62ce9cfd5660
grep -Fxq 'PKG_VERSION:=2.0.23' "$recipe" || exit 0
grep -Fxq 'PKG_RELEASE:=1' "$recipe" || exit 0
grep -Fxq "PKG_HASH:=$old" "$recipe" || exit 0

sed -i -e 's/^PKG_RELEASE:=1$/PKG_RELEASE:=2/' \
       -e "s/^PKG_HASH:=$old\$/PKG_HASH:=$fixed/" "$recipe"
grep -Fxq "PKG_HASH:=$fixed" "$recipe"
echo 'Applied Mosquitto 2.0.23 source checksum fix'
