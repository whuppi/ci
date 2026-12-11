#!/usr/bin/env bash
# Proves stamp_doc_link.sh offline.
#
# Covers: the link of the old version becomes the link of the new one, a
# prerelease among them; a dot of the version matches a dot only; a link of
# another version and every other line stay; a README with no link and a
# missing README are left alone; a wrong number of arguments and an empty
# version are usage errors.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# link <version>: the line the support tool ends the README's table with.
link() { printf 'Every cell: [docs/SUPPORT.md](https://github.com/o/r/blob/v%s/docs/SUPPORT.md)\n' "$1"; }

{ printf '  r: ^1.2.3\n'; link 0.0.0; link 0a0b0; link 9.9.9; } > "$dir/README.md"
bash "$here/stamp_doc_link.sh" 0.0.0 2.0.0-dev.1 "$dir/README.md"
{ printf '  r: ^1.2.3\n'; link 2.0.0-dev.1; link 0a0b0; link 9.9.9; } > "$dir/want"
cmp -s "$dir/README.md" "$dir/want" || fail "the README is: $(cat "$dir/README.md")"
ok "the old version's link moves, a dot matches a dot only, the other lines stay"

printf 'no link here\n' > "$dir/plain.md"
bash "$here/stamp_doc_link.sh" 0.0.0 1.0.0 "$dir/plain.md"
[ "$(cat "$dir/plain.md")" = "no link here" ] || fail "a README with no link changed"
bash "$here/stamp_doc_link.sh" 0.0.0 1.0.0 "$dir/none.md"
[ ! -e "$dir/none.md" ] || fail "a missing README was created"
ok "a README with no link and a missing README are left alone"

(cd "$dir" && link 1.0.0 > README.md && bash "$here/stamp_doc_link.sh" 1.0.0 1.0.1)
grep -F "/blob/v1.0.1/" "$dir/README.md" > /dev/null || fail "the default path is not README.md of the current folder"
ok "the default README is the current folder's"

# usage <arguments...>: the exit code of a call with them.
usage() {
  local status=0
  bash "$here/stamp_doc_link.sh" "$@" > /dev/null 2> "$dir/err" || status=$?
  echo "$status"
}
[ "$(usage)" = 2 ] || fail "no argument did not exit 2"
[ "$(usage 1.0.0)" = 2 ] || fail "one argument did not exit 2"
[ "$(usage 1 2 3 4)" = 2 ] || fail "four arguments did not exit 2"
[ "$(usage "" 1.0.0)" = 2 ] || fail "an empty version did not exit 2"
ok "a wrong number of arguments and an empty version are usage errors"

echo "stamp_doc_link_test: all cases pass"
