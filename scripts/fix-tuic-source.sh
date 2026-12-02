#!/bin/sh
set -eu

package_dir=package/community/helloworld/tuic-client
recipe=$package_dir/Makefile
[ -f "$recipe" ] || {
    echo "Missing TUIC client recipe: $recipe" >&2
    exit 1
}

# TUIC 2.1.0 removed the feature(ip) gate that the old feed patch deletes.
source_sha256=d2f000280e1bdac313f459a6139049f4290f5027977db4e6b97df6b5dbfa6d4d
grep -qxF "PKG_HASH:=$source_sha256" "$recipe" || exit 0
old_patch=$package_dir/patches/001-Fix-rust-stable-build.patch
patch_sha256=9f25f63aa48e7f56370fa1854f674aec7777d376985f93567f2d434a0eff8fd0
if [ -f "$old_patch" ] && printf '%s  %s\n' "$patch_sha256" "$old_patch" | sha256sum -c --status; then
    rm "$old_patch"
fi

# Generate BoringSSL bindings with the target musl headers.
if ! grep -qF 'BINDGEN_EXTRA_CLANG_ARGS' "$recipe"; then
    sed -i '/^include .*\/rust-package\.mk$/a\
CARGO_PKG_CONFIG_VARS += BINDGEN_EXTRA_CLANG_ARGS="--sysroot=$(TOOLCHAIN_DIR) -isystem $(TOOLCHAIN_DIR)/include"' "$recipe"
fi
