#!/bin/sh
set -eu

# Git archives with populated submodules have different checksums from the old
# feed tarballs. Only correct these two known commit / checksum pairs.
fix_hash() {
    recipe="package/community/helloworld/$1/Makefile"
    [ -f "$recipe" ] || { echo "Missing source recipe: $recipe" >&2; return 1; }
    grep -qxF "PKG_SOURCE_VERSION:=$2" "$recipe" || return 0
    grep -qxF "PKG_MIRROR_HASH:=$3" "$recipe" || return 0
    sed -i "s/^PKG_MIRROR_HASH:=$3\$/PKG_MIRROR_HASH:=$4/" "$recipe"
}

fix_hash simple-obfs 486bebd9208539058e57e23a12f23103016e09b4 \
    7a0154d2de18373e52783d1b64cf5204471049c2d2c64f0b3323d7f430aa4275 \
    4b74fa668b43c59aab533b45b45a9f7a787f720a17a97751754041a561ca1561
fix_hash shadowsocks-libev 9afa3cacf947f910be46b69fc5a7a1fdd02fd5e6 \
    b3898ad0a557bc8b0bbb2f3888101d461944239b0b7d4d4c6f164d73694a4595 \
    000916650c991f3abd9bb65730bb6e94af1539b7e6a4e29ef5d0c760fd72f6ba
