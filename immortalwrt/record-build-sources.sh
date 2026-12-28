#!/usr/bin/env bash
# Both Wi-Fi 7 jobs run this in the final artifact directory.
set -euo pipefail

fail() { printf 'Firmware provenance: %s\n' "$*" >&2; exit 1; }

for key in SOURCE_SHA MEDYMA_LUCI_SHA GITHUB_SHA; do
    [[ ${!key:-} =~ ^[0-9a-f]{40}$ ]] || fail "missing or invalid $key"
done
source_tree="$GITHUB_WORKSPACE/openwrt"
source_head=$(git -C "$source_tree" rev-parse --verify 'HEAD^{commit}')
workflow_head=$(git -C "$GITHUB_WORKSPACE" rev-parse --verify 'HEAD^{commit}')
[[ "$source_head" == "$SOURCE_SHA" ]] || fail 'firmware checkout changed during build'
[[ "$workflow_head" == "$GITHUB_SHA" ]] || fail 'workflow checkout does not match the triggering commit'

# A metadata-only upload must never count as a successful firmware build.
shopt -s nullglob
images=(*-bananapi_bpi-r4-sdcard.img.gz)
(( ${#images[@]} == 1 )) && [[ -s "${images[0]}" ]] || fail 'expected one non-empty BPI-R4 SD image'
{
    printf 'line=%s\nrepository=%s\nbranch=%s\n' "$OPENWRT_LINE" "$REPO_URL" "$REPO_BRANCH"
    printf 'source=%s\nluci=%s\nworkflow=%s\n' "$SOURCE_SHA" "$MEDYMA_LUCI_SHA" "$GITHUB_SHA"
    printf 'run_id=%s\nrun_attempt=%s\n' "$GITHUB_RUN_ID" "$GITHUB_RUN_ATTEMPT"
} > BUILD-INFO
