#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

die() { printf >&2 '%s\n' "$*"; exit 1; }
: "${GITHUB_RUN_ID:?}" "${GITHUB_RUN_ATTEMPT:?}" "${GITHUB_SHA:?}" "${GITHUB_WORKSPACE:?}" "${GITHUB_OUTPUT:?}" "${RUNNER_TEMP:?}"
: "${SOURCE_SHA:?}" "${MEDYMA_LUCI_SHA:?}" "${OPENWRT_LINE:?}" "${OPENWRT_NAME:?}" "${OPENWRT_DEVICE:?}" "${date1:?}"

[[ $GITHUB_RUN_ID =~ ^[1-9][0-9]*$ && $GITHUB_RUN_ATTEMPT =~ ^[1-9][0-9]*$ ]] || die "Invalid Actions run identity"
[[ $date1 =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}$ ]] || die "Invalid build date"
[[ $SOURCE_SHA =~ ^[0-9a-f]{40}$ && $MEDYMA_LUCI_SHA =~ ^[0-9a-f]{40}$ && $GITHUB_SHA =~ ^[0-9a-f]{40}$ ]] || die "Invalid build revision"
[[ $(git -C "$GITHUB_WORKSPACE/openwrt" rev-parse --verify 'HEAD^{commit}') == "$SOURCE_SHA" ]] || die "Firmware checkout changed"
[[ $(git -C "$GITHUB_WORKSPACE" rev-parse --verify 'HEAD^{commit}') == "$GITHUB_SHA" ]] || die "Workflow checkout changed"
case "$OPENWRT_NAME:$OPENWRT_DEVICE:$OPENWRT_LINE" in
    immortalwrt:MT7988_wifi7:25.12|immortalwrt:MT7988:24.10) ;;
    *) die "Unsupported release target" ;;
esac

tag="$date1-run-$GITHUB_RUN_ID-a$GITHUB_RUN_ATTEMPT-${SOURCE_SHA:0:12}-immortalwrt_MT7988_wifi7-$OPENWRT_LINE"
staging=$(mktemp -d "$RUNNER_TEMP/r4-release.XXXXXXXX")
dest="$staging/files"
mkdir "$dest"
cd "$GITHUB_WORKSPACE/openwrt/bin/targets/mediatek/filogic_a73"
shopt -s nullglob
manifests=(*-mediatek-filogic_a73-bananapi_bpi-r4.manifest)
[[ ${#manifests[@]} -eq 1 ]] || die "Expected one normal BPI-R4 firmware manifest"
manifest=${manifests[0]}
[[ -f $manifest && ! -L $manifest && -s $manifest ]] || die "Missing, empty or indirect BPI-R4 manifest"
prefix=${manifest%.manifest}
[[ $prefix =~ ^[A-Za-z0-9._-]+$ ]] || die "Invalid firmware filename"
kernel=$(awk '$1 == "kernel" && $2 == "-" && NF == 3 {print $3}' "$manifest")
[[ $kernel =~ ^[0-9]+\.[0-9]+\.[0-9]+[A-Za-z0-9_+.~-]*$ ]] || die "Missing or ambiguous kernel package in firmware manifest"
assets=("$manifest")
for suffix in emmc-bl31-uboot.fip emmc-preloader.bin initramfs-recovery.itb sdcard.img.gz snand-bl31-uboot.fip snand-preloader.bin squashfs-sysupgrade.itb; do
    assets+=("$prefix-$suffix")
done
if [[ -e kernel-debug.tar.zst ]]; then assets+=(kernel-debug.tar.zst); fi
for file in "${assets[@]}"; do
    [[ -f $file && ! -L $file && -s $file ]] || die "Missing, empty or indirect firmware asset: $file"
    cp --reflink=auto -- "$file" "$dest/"
done
printf 'target=mediatek/filogic_a73/bananapi_bpi-r4\nline=%s\nkernel_package=%s\nsource=%s\nluci=%s\nworkflow=%s\nrun_id=%s\nrun_attempt=%s\n' \
    "$OPENWRT_LINE" "$kernel" "$SOURCE_SHA" "$MEDYMA_LUCI_SHA" "$GITHUB_SHA" "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT" > "$dest/BUILD-INFO"
(cd "$dest" && sha256sum -- * > SHA256SUMS)
{
    printf '📥 BPI-R4 BE14 WiFi7 固件\nTarget line: %s\nWireless: mt_wifi7 / HWIFI; BE14000-20260721\n\n' "$OPENWRT_LINE"
    printf 'Kernel package: `%s`\n\nFirmware: `%s`\n\nLuCI: `%s`\n\nWorkflow: `%s`\n\n' "$kernel" "$SOURCE_SHA" "$MEDYMA_LUCI_SHA" "$GITHUB_SHA"
    printf '[Build run, attempt %s](https://github.com/MedyMa/BananaPi-BPI-R4/actions/runs/%s/attempts/%s)\n' "$GITHUB_RUN_ATTEMPT" "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT"
} > "$staging/release.txt"
printf 'firmware_dir=%s\nrelease_tag=%s\nrelease_body=%s\n' "$dest" "$tag" "$staging/release.txt" >> "$GITHUB_OUTPUT"
