#!/bin/sh
set -eu

# Prefer the reviewed Go line for older proxy builds only when the feed
# ships it. Never downgrade a newer default or require a specific layout.
dir=feeds/packages/lang/golang
values="$dir/golang-values.mk"
preferred=1.27
[ -f "$values" ] && [ -s "$dir/golang$preferred/Makefile" ] || exit 0

current=$(sed -nE 's/^GO_DEFAULT_VERSION[[:space:]]*:?=[[:space:]]*([0-9]+[.][0-9]+)[[:space:]]*$/\1/p' "$values")
if [ "${current%%.*}" = "${preferred%%.*}" ] && [ "${current#*.}" -lt "${preferred#*.}" ]; then
    sed -i -E "s/^GO_DEFAULT_VERSION[[:space:]]*:?=[[:space:]]*[0-9]+[.][0-9]+[[:space:]]*$/GO_DEFAULT_VERSION:=$preferred/" "$values"
fi
