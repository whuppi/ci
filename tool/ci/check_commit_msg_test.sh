#!/usr/bin/env bash
# Proves check_commit_msg.sh offline, with a types file of its own.
#
# The decision: a revert passes; a merge commit passes only from a dev or
# hotfix branch, and any other merge fails with the rule in its message; any
# other message passes when its first line is a title check_title.sh accepts.
# A tool named as the author or in a trailer fails whatever the title is (the
# rules are check_commit_people_test.sh's).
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
# The check reads who git would commit as, so it runs in a repository of its own.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
# A tool's shell exports these, and they would decide who every commit is by.
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
git init -q "$dir/repo"
git -C "$dir/repo" config user.name 'Ada Person'
git -C "$dir/repo" config user.email ada@example.com
cd "$dir/repo"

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

for m in 'feat: x\n\nCo-authored-by: Codex <noreply@openai.com>' 'Revert "feat: x"\n\nAssisted-by: Claude' "Merge branch 'dev'\n\nAssisted-by: Claude"; do
  check "$m"
  [ "$status" = 1 ] || fail "a tool in the message '$m' exited $status: $(cat "$dir/out")"
done
ok "a message that names a tool fails, a revert and a release merge too"

status=0
GIT_AUTHOR_NAME=Codex bash "$here/check_commit_msg.sh" "$dir/msg" > "$dir/out" 2>&1 || status=$?
[ "$status" = 1 ] || fail "a tool author exited $status: $(cat "$dir/out")"
ok "a tool as the author fails"

status=0
bash "$here/check_commit_msg.sh" > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "no argument exited $status, expected 2"
status=0
bash "$here/check_commit_msg.sh" "$dir/none" > "$dir/out" 2>&1 || status=$?
[ "$status" = 2 ] || fail "a missing file exited $status, expected 2"
grep -F "$dir/none" "$dir/out" > /dev/null || fail "the missing file is not named: $(cat "$dir/out")"
ok "no argument and a missing file exit 2, naming the file"

echo "check_commit_msg_test: all cases pass"
