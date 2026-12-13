#!/bin/sh
set -eu

recipe=package/community/helloworld/gn/Makefile
src=b81108519d9a556ae5a36f055214470d8cc7af11
[ -f "$recipe" ] || exit 0
grep -qxF "PKG_SOURCE_VERSION:=$src" "$recipe" || exit 0

fixed='	CXX=clang++ $(PYTHON) $(HOST_BUILD_DIR)/build/gen.py \'
original='	$(PYTHON) $(HOST_BUILD_DIR)/build/gen.py \'
grep -qxF "$fixed" "$recipe" && exit 0
[ "$(grep -xcF "$original" "$recipe")" -eq 1 ] || {
    echo 'Unexpected GN Host/Configure recipe' >&2
    exit 1
}
command -v clang++ >/dev/null || {
    echo 'GN requires the existing runner clang++ toolchain' >&2
    exit 1
}
sed -i 's/^	\$(PYTHON) \$(HOST_BUILD_DIR)\/build\/gen\.py /	CXX=clang++ $(PYTHON) $(HOST_BUILD_DIR)\/build\/gen.py /' "$recipe"
grep -qxF "$fixed" "$recipe"
