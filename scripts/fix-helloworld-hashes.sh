#!/bin/sh
set -eu

# Only adjust the original feed recipes or copies patched with the old hashes.
archive_rule="$(dirname "$0")/helloworld-git-xz.mk"
[ -s "$archive_rule" ] || { echo "Missing archive rule: $archive_rule" >&2; exit 1; }

fix_hash() {
    recipe="package/community/helloworld/$1/Makefile"
    [ -f "$recipe" ] || { echo "Missing source recipe: $recipe" >&2; return 1; }
    grep -qxF "PKG_SOURCE_VERSION:=$2" "$recipe" || return 0
    current=$(sed -n 's/^PKG_MIRROR_HASH:=//p' "$recipe")
    case "$current" in
        "$3"|"$4") ;;
        *) return 0 ;;
    esac
    grep -qxF 'PKG_SOURCE_PROTO:=git' "$recipe" || {
        echo "Unexpected source protocol in $recipe" >&2
        return 1
    }
    sed -i \
        -e 's/^PKG_SOURCE_PROTO:=git$/PKG_SOURCE_PROTO:=git-submodules-xz/' \
        -e "/^PKG_MIRROR_HASH:=$current\$/r $archive_rule" \
        -e "s/^PKG_MIRROR_HASH:=$current\$/PKG_MIRROR_HASH:=$5/" "$recipe"
}

fix_hash simple-obfs 486bebd9208539058e57e23a12f23103016e09b4 \
    7a0154d2de18373e52783d1b64cf5204471049c2d2c64f0b3323d7f430aa4275 \
    4b74fa668b43c59aab533b45b45a9f7a787f720a17a97751754041a561ca1561 \
    be5d0534ee8d373b741c9d543ecadfa79662ade5626c5d3ab33e804a60836950
fix_hash shadowsocks-libev 9afa3cacf947f910be46b69fc5a7a1fdd02fd5e6 \
    b3898ad0a557bc8b0bbb2f3888101d461944239b0b7d4d4c6f164d73694a4595 \
    000916650c991f3abd9bb65730bb6e94af1539b7e6a4e29ef5d0c760fd72f6ba \
    575b21803b28db8ab59ecbdb2cf21c4282881507b3a4267cc24f55bad12819cb
