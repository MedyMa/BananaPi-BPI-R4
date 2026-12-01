#!/usr/bin/env bash
set -euo pipefail

opts=(--recount --ignore-space-change --whitespace=nowarn)
if [[ ${1:-} == --directory=* ]]; then
    opts+=("$1")
    shift
fi
(( $# )) || { echo 'Missing build patch arguments' >&2; exit 1; }
for file in "$@"; do
    [[ -s "$file" ]] || { echo "Missing build patch: $file" >&2; exit 1; }
done

# Check overlapping patches together so re-running a completed series is safe.
if sed 's/\r$//' -- "$@" | git apply "${opts[@]}" --reverse --check - 2>/dev/null; then
    exit 0
fi
sed 's/\r$//' -- "$@" | git apply "${opts[@]}" -
