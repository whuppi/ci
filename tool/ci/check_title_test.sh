#!/usr/bin/env bash
# Proves check_title.sh offline, with a types file of its own.
#
# The decision: a title is `<type>[(<scope>)][!]: <subject>` with a known type.
# Covers: a plain title, one with a scope, one with the breaking mark and one
# with both pass; an unknown type, no colon and space, an empty subject, a type
# that only begins like a known one, and an empty title fail with the types and
# the title in the message; a missing types file fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
printf 'feat\nfix\ndocs\n' > "$dir/types.txt"

# check <title>: sets $status; the error is in $dir/err.
check() {
  status=0
  TITLE="$1" CHECK_TITLE_TYPES="$dir/types.txt" bash "$here/check_title.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

for t in 'feat: a thing' 'fix(parser): a thing' 'feat!: a thing' 'docs(api)!: a thing'; do
  check "$t"
  [ "$status" = 0 ] || fail "'$t' exited $status: $(cat "$dir/err")"
done
ok "a plain title, a scope, the breaking mark and both pass"

for t in 'chore: a thing' 'feat a thing' 'feat:' 'feat: ' 'feature: a thing' 'Feat: a thing' ''; do
  check "$t"
  [ "$status" = 1 ] || fail "'$t' exited $status, expected 1"
  grep -F "with a type of feat fix docs: '$t'" "$dir/err" > /dev/null || fail "the message lacks the types and the title for '$t': $(cat "$dir/err")"
done
ok "an unknown type, a missing colon, an empty subject, a longer type, another case and an empty title fail with the types and the title"

status=0
TITLE='feat: a thing' CHECK_TITLE_TYPES="$dir/none.txt" bash "$here/check_title.sh" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 1 ] || fail "a missing types file exited $status, expected 1"
ok "a missing types file fails"

echo "check_title_test: all cases pass"
