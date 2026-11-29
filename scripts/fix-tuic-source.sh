#!/bin/sh
set -eu

recipe=package/community/helloworld/tuic-client/Makefile
[ -f "$recipe" ] || {
    echo "Missing TUIC client recipe: $recipe" >&2
    exit 1
}

# Upstream removed the v1.7.2 tag. Its release commit is still available.
grep -qxF 'PKG_VERSION:=1.7.2' "$recipe" || exit 0
grep -qxF 'PKG_SOURCE_URL:=https://codeload.github.com/Itsusinn/tuic/tar.gz/v$(PKG_VERSION)?' "$recipe" || exit 0

sed -i \
    -e 's|^PKG_SOURCE_URL:=.*|PKG_SOURCE_URL:=https://codeload.github.com/Itsusinn/tuic/tar.gz/14fa17c4628d60735fd396b9b1f5c6e7472dcbdd?|' \
    -e 's|^PKG_HASH:=.*|PKG_HASH:=f383106480fe1b22237a855835876e2d253c3ee58bbba75065dce1ab5ab00d05|' \
    "$recipe"
