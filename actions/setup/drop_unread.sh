#!/usr/bin/env bash
# Deletes from a repository's work tree every tracked file that its
# tool/unread.txt names, so that no row reads one; a row that does then fails
# on its next run. Git decides what matches (the same rules that make the
# support tool check the list). Prints nothing when the list is absent.
# Usage: drop_unread.sh [repository directory, default .]
set -euo pipefail

dir="${1:-.}"
list="$dir/tool/unread.txt"
[ -f "$list" ] || exit 0
if ! git -C "$dir" rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  echo "::error::unread: $dir holds tool/unread.txt but is not a git work tree" >&2
  exit 1
fi

names="$(git -C "$dir" ls-files -z -c -i --exclude-from=tool/unread.txt | tr '\0' '\n')"
count="$(grep -c . <<< "$names" || true)"
echo "::notice::unread: removed $count files no row reads"
echo "::group::unread files"
while IFS= read -r name; do
  [ -n "$name" ] || continue
  echo "$name"
  rm -f -- "$dir/$name"
done <<< "$names"
echo "::endgroup::"
