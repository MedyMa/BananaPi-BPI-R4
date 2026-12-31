#!/usr/bin/env bash
# Retry ambiguous upload/delete responses only after reading GitHub's inventory.
set -euo pipefail
cd "${FIRMWARE:?}"
tag=${RELEASE_TAG:?}
api="repos/${GITHUB_REPOSITORY:?}/releases"
release=$(gh api "$api/tags/$tag")
id=$(jq -er '.id' <<<"$release")
[[ $(jq -r .tag_name <<<"$release") == "$tag" ]]
if [[ -n ${REPAIR_RUN:-} ]]; then
    # Never roll a newer release back to a previous run.
    grep -Fxq "run_id=$REPAIR_RUN" BUILD-INFO
    info=$(jq -er '.assets[] | select(.name=="BUILD-INFO") | .digest' <<<"$release")
    [[ "$info" == "sha256:$(sha256sum BUILD-INFO | cut -d' ' -f1)" ]] || exit 1
fi
declare -A expected
for file in *; do
    [[ -f "$file" && ! -L "$file" && -s "$file" && "$file" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]*$ ]]
    expected[$file]="sha256:$(sha256sum "$file" | cut -d' ' -f1)"
done
matches() {
    jq -e --arg name "$1" --arg hash "${expected[$1]}" \
        'any(.assets[]; .name==$name and .state=="uploaded" and .digest==$hash)' <<<"$release" >/dev/null
}
for pass in 1 2 3 4; do
    if (( pass > 1 )); then
        sleep "$((pass * 3))"
        release=$(gh api "$api/$id")
    fi
    missing=0
    for file in *; do
        if matches "$file"; then continue; fi
        missing=1
        echo "Missing or mismatched asset: $file (pass $pass)"
        if (( pass < 4 )); then
            gh release upload "$tag" "$file" -R "$GITHUB_REPOSITORY" --clobber || echo "Will check server state again"
        fi
    done
    if (( ! missing )); then
        echo "Verified ${#expected[@]} asset digests for $tag"
        exit 0
    fi
done
exit 1
