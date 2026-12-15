#!/usr/bin/env bash
# Proves label_from_title.sh offline: a stub gh records the label calls.
# Covers: a fix title adds bug; a feat title adds feature; a fix and a feat
# word that does not carry the form adds nothing; feat wins only when fix is
# absent (the elif); a dev → prod pair adds release beside the type label;
# other branch pairs add none; a failed call is passed over; a hostile title
# adds nothing and runs nothing. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >> "$CALLS"
if [ -n "${STUB_FAIL:-}" ]; then exit 1; fi
case "$*" in *--jq*) printf '%s\n' "${CURRENT:-}" ;; esac
STUB
chmod +x "$dir/bin/gh"

run() {  # TITLE and HEAD/BASE come from the caller; calls in $dir/calls
  : > "$dir/calls"
  status=0
  (REPO=o/r PR=7 HEAD="${P_HEAD:-x}" BASE="${P_BASE:-y}" CALLS="$dir/calls" \
    CURRENT="${P_CURRENT:-}" PATH="$dir/bin:$PATH" GH_TOKEN=x bash "$here/label_from_title.sh") > "$dir/out" 2>&1 || status=$?
}
called() { grep -F -- "labels[]=$1" "$dir/calls" > /dev/null || fail "no label '$1': $(cat "$dir/calls")"; }
not_called() { if grep -F -- "labels[]" "$dir/calls" | grep -F -- "$1" > /dev/null; then fail "unexpected label '$1': $(cat "$dir/calls")"; fi; }

TITLE='fix: a crash' run
[ "$status" = 0 ] || fail "fix exited $status: $(cat "$dir/out")"
called bug
not_called feature
TITLE='fix(parser): a crash' run
called bug
ok "a fix title, plain or scoped, adds bug"

TITLE='feat: a want' run
called feature
TITLE='feat(api)!: breaking' run
called feature
ok "a feat title, with scope and breaking mark, adds feature"

TITLE='feature: not a feat type' run
not_called feature
TITLE='fixes' run
not_called bug
ok "a word that only begins like a type adds nothing"

TITLE='fixed: not the form' run
not_called bug
ok "a fix-prefixed word with a colon is not a fix type"

TITLE='feat: x' P_HEAD=dev P_BASE=prod run
called feature
called release
TITLE='docs: x' P_HEAD=dev P_BASE=prod run
called release
not_called feature
TITLE='docs: x' P_HEAD=main P_BASE=prod run
not_called release
TITLE='docs: x' P_HEAD=dev P_BASE=main run
not_called release
ok "only a dev to prod pair adds release"

TITLE='feat: x' STUB_FAIL=1 run
[ "$status" = 0 ] || fail "a failed call stopped the job: exit $status"
grep -F "::warning::triage: label feature could not be added" "$dir/out" > /dev/null \
  || fail "a failed label call does not name the label: $(cat "$dir/out")"
ok "a failed label call warns, naming the label, and the job passes"

TITLE='fix: a crash' P_CURRENT=$'feature\nbug' run
called bug
grep -F -- "-X DELETE repos/o/r/issues/7/labels/feature" "$dir/calls" > /dev/null || fail "feature not taken off a fix: $(cat "$dir/calls")"
grep -F -- "-X DELETE repos/o/r/issues/7/labels/bug" "$dir/calls" > /dev/null && fail "bug taken off a fix: $(cat "$dir/calls")"
ok "a fix title takes feature off and keeps bug"

TITLE='feat: a want' P_CURRENT=$'bug' run
called feature
grep -F -- "-X DELETE repos/o/r/issues/7/labels/bug" "$dir/calls" > /dev/null || fail "bug not taken off a feat: $(cat "$dir/calls")"
ok "a feat title takes bug off"

TITLE='docs: x' P_CURRENT=$'bug\nfeature\nci' run
[ "$status" = 0 ] || fail "a docs title exited $status"
grep -F -- "-X DELETE repos/o/r/issues/7/labels/bug" "$dir/calls" > /dev/null || fail "bug stayed on a docs title: $(cat "$dir/calls")"
grep -F -- "-X DELETE repos/o/r/issues/7/labels/feature" "$dir/calls" > /dev/null || fail "feature stayed on a docs title: $(cat "$dir/calls")"
grep -F -- "-X DELETE repos/o/r/issues/7/labels/ci" "$dir/calls" > /dev/null && fail "a path label was taken off by the title: $(cat "$dir/calls")"
ok "a title of neither type takes both type labels off and leaves the others"

TITLE='fix: a crash' P_CURRENT=$'' run
grep -F -- "-X DELETE" "$dir/calls" > /dev/null && fail "a label the pull request lacks was deleted: $(cat "$dir/calls")"
ok "a label the pull request does not carry is not deleted"

TITLE='docs: x' P_HEAD=main P_BASE=prod P_CURRENT=$'release' run
grep -F -- "-X DELETE repos/o/r/issues/7/labels/release" "$dir/calls" > /dev/null \
  || fail "release stayed on a pair that is not dev to prod: $(cat "$dir/calls")"
ok "release is taken off when the pair is not dev to prod"

TITLE='docs: x' P_HEAD=dev P_BASE=prod P_CURRENT=$'release' run
grep -F -- "-X DELETE" "$dir/calls" > /dev/null && fail "release was taken off a dev to prod pair: $(cat "$dir/calls")"
ok "release stays on a dev to prod pair"

TITLE='feat: `touch /tmp/pwned` $(id)' run
[ "$status" = 0 ] || fail "a hostile title exited $status"
if [ -e /tmp/pwned ]; then fail "a command inside the title ran"; fi
called feature
ok "a hostile title is only compared, and its text never runs"

echo "label_from_title_test: all cases pass"
