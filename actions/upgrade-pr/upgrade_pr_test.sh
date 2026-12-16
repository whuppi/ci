#!/usr/bin/env bash
# Proves upgrade_pr.sh offline, with stubs for git and gh that record each call.
#
# The script decides two things. prepare: the branch always starts again from
# the base, and the open pull request's number is found. open: whether there is
# anything to commit, and then whether to open a pull request or update the
# one that is there; with nothing to commit, an open one is closed.
# Covers: prepare with no pull request (new branch, empty result) and with one
# (a new branch from the base all the same, its number as the result), the
# label made from the inputs; open with nothing changed (no commit, no push,
# exit 0) and with nothing changed while a pull request is open (it is closed
# and its branch deleted), with no pull request (force push, a draft with the
# base, the label, the title and the body file), with one (a force push, an
# edit of title and body, no create),
# the paths passed one to a line and the default -u; a missing branch, title
# or body file fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# git: records the call; `diff --cached --quiet` says "nothing staged" (exit 0)
# unless STUB_CHANGED is set.
cat > "$dir/bin/git" <<'STUB'
#!/usr/bin/env bash
echo "git $*" >> "$STUB_CALLS"
case "$1 $2 ${3:-}" in
  "diff --cached --quiet") [ -z "${STUB_CHANGED:-}" ] ;;
esac
STUB
# gh: records the call; `pr list` prints STUB_EXISTING; `label list` prints
# STUB_LABELS (the label of the inputs unless it is set empty).
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$STUB_CALLS"
case "$1 $2" in
  "pr list") printf '%s\n' "${STUB_EXISTING:-}" ;;
  "label list") printf '%s\n' "${STUB_LABELS-upgrade-pins}" ;;
esac
STUB
chmod +x "$dir/bin/git" "$dir/bin/gh"
echo "the body" > "$dir/body.md"

# run <phase> [VAR=value ...]: sets $status; calls in $dir/calls, result in $dir/result.
run() {
  local phase="$1"
  shift
  : > "$dir/calls"
  : > "$dir/result"
  status=0
  env PATH="$dir/bin:$PATH" STUB_CALLS="$dir/calls" RESULT_FILE="$dir/result" \
    INPUTS_BRANCH=chore/pins INPUTS_LABEL=upgrade-pins INPUTS_LABEL_TEXT="A pin bump" \
    INPUTS_BASE=main INPUTS_TITLE="chore: bump pinned versions" INPUTS_BODY_FILE="$dir/body.md" \
    "$@" bash "$here/upgrade_pr.sh" "$phase" > "$dir/out" 2> "$dir/err" || status=$?
}
called() { grep -F -x -- "$1" "$dir/calls" > /dev/null || fail "no call '$1': $(cat "$dir/calls")"; }
not_called() { grep -F -- "$1" "$dir/calls" > /dev/null && fail "a call with '$1' was made: $(cat "$dir/calls")"; return 0; }

# --- prepare ------------------------------------------------------------------

run prepare
[ "$status" = 0 ] || fail "prepare with no pull request exited $status: $(cat "$dir/err")"
called "gh label list --limit 500 --json name --jq .[].name"
not_called "gh label create"
called "git checkout -B chore/pins"
not_called "git fetch"
[ "$(cat "$dir/result")" = "existing-pr=" ] || fail "the result is '$(cat "$dir/result")', want an empty existing-pr"

run prepare STUB_LABELS=
[ "$status" != 0 ] || fail "prepare with no label in the repository exited 0"
grep -F "label upgrade-pins is not in the repository: run the label sync" "$dir/err" > /dev/null \
  || fail "no label-sync message: $(cat "$dir/err")"
not_called "gh pr list"

run prepare INPUTS_LABEL= INPUTS_LABEL_ROLE=pin-bump
[ "$status" = 0 ] || fail "a role of the table did not resolve: $(cat "$dir/err")"
called "gh label list --limit 500 --json name --jq .[].name"
called "git checkout -B chore/pins"
ok "a label given by its role in tool/labels.json is the label of that role"

run prepare INPUTS_LABEL= INPUTS_LABEL_ROLE=no-such-role
[ "$status" != 0 ] || fail "an unknown role exited 0"
grep -F "no label of tool/labels.json has the role no-such-role" "$dir/err" > /dev/null \
  || fail "no role message: $(cat "$dir/err")"
ok "a role no label of the table has stops the run, naming it"
ok "with no open pull request the branch starts new and the result is empty"

run prepare STUB_EXISTING=41
[ "$status" = 0 ] || fail "prepare with a pull request exited $status: $(cat "$dir/err")"
called "git checkout -B chore/pins"
not_called "git fetch"
not_called "origin/chore/pins"
[ "$(cat "$dir/result")" = "existing-pr=41" ] || fail "the result is '$(cat "$dir/result")', want existing-pr=41"
ok "with an open pull request the branch still starts again from the base, and the number is the result"

# --- open ---------------------------------------------------------------------

run open
[ "$status" = 0 ] || fail "open with nothing changed exited $status: $(cat "$dir/err")"
called "git add -u"
not_called "git commit"
not_called "git push"
not_called "gh pr"
grep -F "nothing changed" "$dir/out" > /dev/null || fail "no word that nothing changed: $(cat "$dir/out")"
ok "nothing changed: no commit, no push, no pull request, and the step ends well"

run open INPUTS_EXISTING=41
[ "$status" = 0 ] || fail "open with nothing changed and a pull request exited $status: $(cat "$dir/err")"
not_called "git push"
called "gh pr close 41 --delete-branch --comment The base already has every version this pull request brought, so it is closed."
ok "nothing changed while a pull request is open: the base has it all, so the pull request is closed"

run open STUB_CHANGED=1
[ "$status" = 0 ] || fail "open with no pull request exited $status: $(cat "$dir/err")"
called "git commit -m chore: bump pinned versions"
called "git push --force origin chore/pins"
called "gh pr create --base main --head chore/pins --title chore: bump pinned versions --label upgrade-pins --draft --body-file $dir/body.md"
not_called "gh pr edit"
ok "no pull request yet: a push with force and a draft with the base, the label, the title and the body"

run open STUB_CHANGED=1 INPUTS_EXISTING=41
[ "$status" = 0 ] || fail "open with a pull request exited $status: $(cat "$dir/err")"
called "git push --force origin chore/pins"
called "gh pr edit 41 --title chore: bump pinned versions --body-file $dir/body.md"
not_called "gh pr create"
ok "a pull request is open: the branch made anew is pushed with force, and its title and body are rewritten"

run open STUB_CHANGED=1 INPUTS_PATHS="tool/versions.env
:(glob)**/.fvmrc"
called "git add tool/versions.env :(glob)**/.fvmrc"
ok "the paths to add are passed one to a line"

# --- refusals -----------------------------------------------------------------

run prepare INPUTS_BRANCH=
[ "$status" = 1 ] || fail "no branch exited $status, expected 1"
grep -F "::error::upgrade-pr: INPUTS_BRANCH is not set" "$dir/err" > /dev/null || fail "no message: $(cat "$dir/err")"
run open INPUTS_TITLE=
[ "$status" = 1 ] || fail "no title exited $status, expected 1"
run open INPUTS_BODY_FILE="$dir/none.md"
[ "$status" = 1 ] || fail "a body file that is not there exited $status, expected 1"
grep -F "INPUTS_BODY_FILE names no file" "$dir/err" > /dev/null || fail "no message: $(cat "$dir/err")"
not_called "git add"
run other
[ "$status" = 2 ] || fail "an unknown phase exited $status, expected 2"
ok "a missing branch, title or body file fails before anything is done, and an unknown phase is a usage error"

# The composite exports every input the script reads. An input the action does
# not pass is never set in a run, so the script's own tests (which set it
# themselves) cannot see the gap.
for name in $(grep -o 'INPUTS_[A-Z_]*' "$here/upgrade_pr.sh" | sort -u); do
  grep -q "^        $name: " "$here/action.yml" \
    || fail "action.yml does not pass $name, which upgrade_pr.sh reads"
done
ok "action.yml passes every input upgrade_pr.sh reads"

echo "upgrade_pr_test: all cases pass"
