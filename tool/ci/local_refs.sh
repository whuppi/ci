#!/usr/bin/env bash
# Rewrites the internal refs of a checkout of this repository to local paths,
# so a pull request's own code runs where a ref says @main: in every action.yml
# under <checkout dir>/actions, each `uses: whuppi/ci/<path>@main` becomes
# `uses: ./<prefix>/<path>`, or `uses: ./<path>` when the prefix is `.` (the
# checkout is the workspace root). A ref with another owner or another tag is left
# alone. Each file is written through a temporary file beside it and moved over
# the original.
#
# Prints how many refs it changed. Exit 1 when it changed none (a second run
# changes nothing), 2 on a usage error.
#
# Usage: local_refs.sh <checkout dir> <prefix>
set -euo pipefail

[ $# -eq 2 ] || { echo "usage: $0 <checkout dir> <prefix>" >&2; exit 2; }
root="$1"
prefix="$2"
[ -d "$root/actions" ] || { echo "local_refs: no actions folder in $root" >&2; exit 2; }
# The prefix `.` is the checkout at the workspace root: `./<path>`, not `././<path>`.
target="./$prefix"
if [ "$prefix" = . ]; then target="."; fi

re='^([[:space:]]*(-[[:space:]]+)?uses:[[:space:]]+)whuppi/ci/([^@[:space:]]+)@main([[:space:]]*(#.*)?)$'

total=0
while IFS= read -r file; do
  tmp="$(mktemp "$file.XXXXXX")"
  changed=0
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ $re ]]; then
      line="${BASH_REMATCH[1]}$target/${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
      changed=$((changed + 1))
    fi
    printf '%s\n' "$line" >> "$tmp"
  done < "$file"
  if [ "$changed" -gt 0 ]; then
    chmod 644 "$tmp"
    mv "$tmp" "$file"
    total=$((total + changed))
  else
    rm -f "$tmp"
  fi
done < <(find "$root/actions" -name action.yml | sort)

echo "local_refs: $total refs changed"
[ "$total" -gt 0 ] || exit 1
