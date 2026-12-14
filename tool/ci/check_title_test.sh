#!/usr/bin/env bash
# Proves check_title.sh offline, with a types file of its own.
#
# The decision: a title is `<type>[(<scope>)][!]: <subject>` with a known type.
# Covers: a plain title, one with a scope, one with the breaking mark and one
# with both pass; an unknown type, no colon and space, an empty subject, a type
# that only begins like a known one, and an empty title fail with the types and
# the title in the message; a missing types file fails; a workspace with its own
# tool/commit-types.txt wins and its absence falls back to the script's
# repository. Run by `make test-tools`.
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
TITLE='feat: a thing' CHECK_TITLE_TYPES="$dir/none.txt" bash "$here/check_title.sh" > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "a missing types file exited $status, expected 1"
ok "a missing types file fails"

# The consumer override: a workspace with its own tool/commit-types.txt wins
# over the file of the repository that holds the script; without one the
# script's own repository answers.
mkdir -p "$dir/ci/tool/ci" "$dir/ws/tool"
cp "$here/check_title.sh" "$here/capability_lib.sh" "$here/wait_lib.sh" "$dir/ci/tool/ci/"
printf 'feat\nfix\n' > "$dir/ci/tool/commit-types.txt"
printf 'chore\n' > "$dir/ws/tool/commit-types.txt"
status=0
(cd "$dir/ws" && TITLE='chore: tidy' bash "$dir/ci/tool/ci/check_title.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "the workspace types file did not win: $(cat "$dir/out")"
status=0
(cd "$dir/ws" && TITLE='feat: new' bash "$dir/ci/tool/ci/check_title.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "a type outside the workspace list passed: $(cat "$dir/out")"
rm "$dir/ws/tool/commit-types.txt"
rmdir "$dir/ws/tool" "$dir/ws"
mkdir -p "$dir/ws"
status=0
(cd "$dir/ws" && TITLE='feat: new' bash "$dir/ci/tool/ci/check_title.sh") > "$dir/out" 2>&1 || status=$?
[ "$status" = 0 ] || fail "without a workspace file the repository list did not answer: $(cat "$dir/out")"
ok "a workspace tool/commit-types.txt wins, and its absence falls back to the script's repository"

echo "check_title_test: all cases pass"
