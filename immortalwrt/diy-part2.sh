#!/bin/bash

sed -i 's/192.168.1.1/192.168.2.1/g' package/base-files/files/bin/config_generate

bash "$GITHUB_WORKSPACE/scripts/apply-patches.sh" --directory=package/kernel/mt76 \
    "$GITHUB_WORKSPACE/patches/filogic/mt76/1005-mt76-makefile-wed-enable-mt7990-firmware.patch"
