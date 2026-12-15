#!/usr/bin/env bash
# Proves guard_labels.sh offline: a stub gh records each call. Covers: a label
# on the wrong kind of object is taken off with one comment that names the
# target and says what the label is for; a machine's label set by a person is
# taken off; a machine's label set by a bot stays; a request on a pull request
# stays; a label the table does not know is left alone. Run by
# `make test-tools`.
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
exit 0
STUB
chmod +x "$dir/bin/gh"

run() {  # run <OBJECT> <LABEL> <SENDER_TYPE>; calls land in $dir/calls
  : > "$dir/calls"
  env PATH="$dir/bin:$PATH" CALLS="$dir/calls" REPO=o/r NUMBER=7 GH_TOKEN=x \
    OBJECT="$1" LABEL="$2" SENDER_TYPE="$3" bash "$here/guard_labels.sh" > "$dir/out" 2>&1
}

run issue ci User
grep -F -- "-X DELETE repos/o/r/issues/7/labels/ci" "$dir/calls" > /dev/null || fail "a pull-request label on an issue stayed: $(cat "$dir/calls")"
grep -F "Removed \`ci\`: it applies to pull requests, and this is issue. The label is for this: The pull request changes CI" "$dir/calls" > /dev/null \
  || fail "the comment does not say what the label is for: $(cat "$dir/calls")"
ok "a pull request label on an issue is taken off, one comment says what it is for"

run issue bug User
[ "$(grep -c -- 'DELETE' "$dir/calls")" = 0 ] || fail "a label that applies to both kinds was taken off an issue: $(cat "$dir/calls")"
ok "a label that applies to issues and pull requests stays on an issue"

run pull-request upgrade-pins User
grep -F -- "-X DELETE repos/o/r/issues/7/labels/upgrade-pins" "$dir/calls" > /dev/null \
  || fail "a machine's label set by a person stayed: $(cat "$dir/calls")"
grep -F "a person does not set it, the workflows do" "$dir/calls" > /dev/null || fail "the comment does not say why: $(cat "$dir/calls")"
ok "a machine's label set by a person is taken off"

run pull-request upgrade-pins Bot
[ ! -s "$dir/calls" ] || [ "$(grep -c -- 'DELETE' "$dir/calls")" = 0 ] || fail "a machine's label set by a bot was taken off: $(cat "$dir/calls")"
ok "a machine's label set by a bot stays"

run pull-request bug User
[ "$(grep -c -- 'DELETE' "$dir/calls")" = 0 ] || fail "a label a person or a workflow may set was taken off: $(cat "$dir/calls")"
ok "a label either may set stays, whoever sets it"

run pull-request test-pair-wise User
[ "$(grep -c -- 'DELETE' "$dir/calls")" = 0 ] || fail "a request on a pull request was taken off: $(cat "$dir/calls")"
ok "a request on a pull request stays"

run pull-request hosted-runners User
[ "$(grep -c -- 'DELETE' "$dir/calls")" = 0 ] || fail "a state on a pull request was taken off: $(cat "$dir/calls")"
ok "a state on a pull request stays"

run pull-request not-in-the-table User
[ ! -s "$dir/calls" ] || fail "a label the table does not know made a call: $(cat "$dir/calls")"
ok "a label the table does not know is left alone"

echo "guard_labels_test: all cases pass"
