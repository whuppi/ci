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
STUB
chmod +x "$dir/bin/gh"

run() {  # TITLE and HEAD/BASE come from the caller; calls in $dir/calls
  : > "$dir/calls"
  status=0
  (REPO=o/r PR=7 HEAD="${P_HEAD:-x}" BASE="${P_BASE:-y}" CALLS="$dir/calls" \
    PATH="$dir/bin:$PATH" GH_TOKEN=x bash "$here/label_from_title.sh") > "$dir/out" 2>&1 || status=$?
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
[ "$status" = 0 ] || fail "a failed call raised a fuss: exit $status"
ok "a failed label call is passed over"

TITLE='feat: `touch /tmp/pwned` $(id)' run
[ "$status" = 0 ] || fail "a hostile title exited $status"
if [ -e /tmp/pwned ]; then fail "a command inside the title ran"; fi
called feature
ok "a hostile title is only compared, and its text never runs"

echo "label_from_title_test: all cases pass"
