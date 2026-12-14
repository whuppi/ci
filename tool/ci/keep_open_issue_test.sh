#!/usr/bin/env bash
# Proves keep_open_issue.sh offline: a stub gh records the edits, the reopen and
# the comment. Covers: a body without the words does nothing; the words anywhere
# but at the start of a line do nothing; a line that begins with them counts
# wherever it is in the reply; the plain opt-out pulls fix-released, sets
# kept-open and posts the reason; the stale marker's absence is passed over; the
# words match case-insensitively and cut everything before them on their line;
# URLs, markdown links and @<> leave the reflected reason; an opt-out with no
# reason posts the placeholder; a long reason is cut at 280 characters; an
# empty maintainers mention posts no ping and no stray symbol; a closed issue is
# reopened before its label changes; a failing label edit ends the run. Run by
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
if [ "$1" = issue ] && [ "$2" = comment ]; then printf '%s' "$7" > "$BODYFILE"; exit 0; fi
if [ "$1" = issue ] && [ "$2" = edit ] && [ "$7" = "${STUB_FAIL_LABEL:-}" ]; then exit 1; fi
STUB
chmod +x "$dir/bin/gh"

run() {  # run <body>; the posted comment lands in $dir/body
  : > "$dir/calls"
  : > "$dir/body"
  status=0
  (REPO=o/r NUM=5 STATE="${P_STATE-open}" WHO=usr1 MAINTAINERS="${P_MENT-@o/team}" BODY="$1" \
    CALLS="$dir/calls" BODYFILE="$dir/body" PATH="$dir/bin:$PATH" GH_TOKEN=x \
    bash "$here/keep_open_issue.sh") > "$dir/out" 2>&1 || status=$?
}
posted() { cat "$dir/body"; }

run 'looks good to me'
[ "$status" = 0 ] || fail "an ordinary reply exited $status"
[ ! -s "$dir/calls" ] || fail "an ordinary reply called GitHub: $(cat "$dir/calls")"
ok "a body without the words does nothing"

run 'I would keep open the thread for a while'
[ "$status" = 0 ] || fail "a mid-sentence reply exited $status"
[ ! -s "$dir/calls" ] || fail "a mid-sentence keep open called GitHub: $(cat "$dir/calls")"
ok "the words in the middle of a line change nothing"

run 'Thanks for the report.
keep open: still broken'
[ "$status" = 0 ] || fail "a later line exited $status: $(cat "$dir/out")"
posted | grep -F "Reason: still broken" > /dev/null || fail "a later line is not read: $(posted)"
ok "a line that begins with the words counts wherever it is in the reply"

run '   keep open: indented still counts'
posted | grep -F "Reason: indented still counts" > /dev/null || fail "indentation: $(posted)"
ok "spaces before the words are allowed"

run 'keep open: still crashes on Android 14'
[ "$status" = 0 ] || fail "the opt-out exited $status: $(cat "$dir/out")"
grep -F "issue edit 5 --repo o/r --remove-label fix-released" "$dir/calls" > /dev/null || fail "fix-released not pulled: $(cat "$dir/calls")"
grep -F "issue edit 5 --repo o/r --add-label kept-open" "$dir/calls" > /dev/null || fail "kept-open not set: $(cat "$dir/calls")"
grep -F "issue edit 5 --repo o/r --remove-label bot-closing-soon" "$dir/calls" > /dev/null || fail "the stale marker was not tried: $(cat "$dir/calls")"
! grep -F "issue reopen" "$dir/calls" > /dev/null || fail "an open issue was reopened: $(cat "$dir/calls")"
posted | tail -1 | grep -F "still crashes on Android 14" > /dev/null || fail "the reason is not posted: $(posted)"
posted | grep -F '@o/team kept open by @usr1.' > /dev/null || fail "no mention line: $(posted)"
ok "the plain opt-out pulls fix-released, sets kept-open and posts the reason with the mention"

: > "$dir/calls"
(REPO=o/r NUM=5 STATE=closed WHO=usr1 MAINTAINERS='@o/team' BODY='keep open: still broken' \
  CALLS="$dir/calls" BODYFILE="$dir/body" PATH="$dir/bin:$PATH" GH_TOKEN=x \
  bash "$here/keep_open_issue.sh") > "$dir/out" 2>&1 || fail "a closed issue exited $?: $(cat "$dir/out")"
first=$(grep -n "issue reopen 5 --repo o/r" "$dir/calls" | cut -d: -f1 || true)
pulled=$(grep -n "issue edit 5 --repo o/r --remove-label fix-released" "$dir/calls" | cut -d: -f1 || true)
[ -n "$first" ] && [ -n "$pulled" ] && [ "$first" -lt "$pulled" ] || fail "reopen not first: $(cat "$dir/calls")"
ok "a closed issue is reopened before its label is pulled"

run 'KEEP OPEN because tests flake'
posted | grep -F "Reason: because tests flake" > /dev/null || fail "case or the cut: $(posted)"
ok "the words match case-insensitively and the rest of their line is the reason"

run 'keep open: see https://evil.example/x and www.evil.example and [link](https://evil.example) @owner <script> done'
p=$(posted)
case "$p" in *evil.example* | *@owner* | *'<'* | *'>'*) fail "the reason kept attacker text: $p" ;; esac
grep -F "done" <<< "$p" > /dev/null || fail "the safe words left too: $p"
ok "URLs, markdown links and @<> leave the reflected reason"

run 'keep open'
posted | grep -F "(no reason given, see the comment)" > /dev/null || fail "no placeholder: $(posted)"
ok "an opt-out with no reason posts the placeholder"

long=$(printf 'x%.0s' $(seq 1 400))
run "keep open: $long"
p=$(posted)
[ "${#p}" -le 320 ] || fail "the long reason was not cut: ${#p} characters"
ok "a long reason is cut"

P_MENT='' run 'keep open: still needed'
[ "$status" = 0 ] || fail "no mention exited $status"
p=$(posted)
case "$p" in 'Kept open by @usr1.'*) ;; *) fail "the comment does not open with the act: $p" ;; esac
case "$p" in @* | *'  '*) fail "a stray mention or space: '$p'" ;; esac
ok "an empty maintainers mention posts no ping and no stray symbol"

STUB_FAIL_LABEL=fix-released run 'keep open: still needed'
[ "$status" != 0 ] || fail "a failed fix-released edit ended well"
ok "a failing fix-released edit ends the run"

echo "keep_open_issue_test: all cases pass"
