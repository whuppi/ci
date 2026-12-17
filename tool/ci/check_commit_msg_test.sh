#!/usr/bin/env bash
# Proves check_commit_msg.sh offline, with a types file of its own.
#
# The decision: a revert passes; a merge commit passes only from a dev or
# hotfix branch, and any other merge fails with the rule in its message; any
# other message passes when its first line is a title check_title.sh accepts.
# Covers: a valid title, a title of an unknown form (failing with the title in
# the message), a revert, a release merge, a branch merge, a body after a valid
# first line, a missing message file and no argument (exit 2). Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
printf 'feat\nfix\n' > "$dir/types.txt"

# check <message>: writes it to $dir/msg, runs the check; sets $status, output in $dir/out.
check() {
  printf '%b' "$1" > "$dir/msg"
  status=0
  CHECK_TITLE_TYPES="$dir/types.txt" bash "$here/check_commit_msg.sh" "$dir/msg" > "$dir/out" 2>&1 || status=$?
}

check 'feat: a thing'
[ "$status" = 0 ] || fail "a valid title exited $status: $(cat "$dir/out")"
ok "a valid title passes"

check 'added a thing'
[ "$status" = 1 ] || fail "an unknown form exited $status, expected 1"
grep -F "'added a thing'" "$dir/out" >/dev/null || fail "the title is not named: $(cat "$dir/out")"
ok "a title of an unknown form fails, with the title named"

check 'Revert "feat: a thing"'
[ "$status" = 0 ] || fail "a revert exited $status: $(cat "$dir/out")"
ok "a revert passes"

for m in "Merge branch 'dev' of github.com/x" "Merge branch hotfix/1" "Merge remote-tracking branch 'origin/dev' into main"; do
  check "$m"
  [ "$status" = 0 ] || fail "'$m' exited $status: $(cat "$dir/out")"
done
ok "a merge from a dev or hotfix branch passes"

check 'Merge branch feature/x'
[ "$status" = 1 ] || fail "a feature merge exited $status, expected 1"
grep -F "Merge commits are not allowed" "$dir/out" >/dev/null || fail "the merge rule is not stated: $(cat "$dir/out")"
ok "a merge of another branch fails with the rule"

check 'feat: ok\n\nbody text that is not a title'
[ "$status" = 0 ] || fail "a body after a valid first line exited $status: $(cat "$dir/out")"
ok "only the first line is checked"

status=0
bash "$here/check_commit_msg.sh" > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "no argument exited $status, expected 2"
status=0
bash "$here/check_commit_msg.sh" "$dir/none" > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "a missing file exited $status, expected 2"
grep -F "$dir/none" "$dir/out" > /dev/null || fail "the missing file is not named: $(cat "$dir/out")"
ok "no argument and a missing file exit 2, naming the file"

echo "check_commit_msg_test: all cases pass"
