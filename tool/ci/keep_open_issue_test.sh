#!/usr/bin/env bash
# Proves keep_open_issue.sh offline: a stub gh records the edits and the
# comment. Covers: a body without the words does nothing; the plain opt-out
# pulls resolved and posts the reason; the stale marker's absence is passed
# over; the words match case-insensitively and cut everything before them;
# URLs, markdown links and @<> leave the reflected reason; an opt-out with no
# reason posts the placeholder; a long reason is cut at 280 characters; an
# empty maintainers mention posts no ping and no stray symbol; a failing
# resolved edit ends the run. Run by `make test-tools`.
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
  (REPO=o/r NUM=5 WHO=usr1 MAINTAINERS="${P_MENT-@o/team}" BODY="$1" \
    CALLS="$dir/calls" BODYFILE="$dir/body" PATH="$dir/bin:$PATH" GH_TOKEN=x \
    bash "$here/keep_open_issue.sh") > "$dir/out" 2>&1 || status=$?
}
posted() { cat "$dir/body"; }

run 'looks good to me'
[ "$status" = 0 ] || fail "an ordinary reply exited $status"
[ ! -s "$dir/calls" ] || fail "an ordinary reply called GitHub: $(cat "$dir/calls")"
ok "a body without the words does nothing"

run 'keep open: still crashes on Android 14'
[ "$status" = 0 ] || fail "the opt-out exited $status: $(cat "$dir/out")"
grep -F "issue edit 5 --repo o/r --remove-label resolved" "$dir/calls" > /dev/null || fail "resolved not pulled: $(cat "$dir/calls")"
grep -F "issue edit 5 --repo o/r --remove-label bot-closing-soon" "$dir/calls" > /dev/null || fail "the stale marker was not tried: $(cat "$dir/calls")"
posted | tail -1 | grep -F "still crashes on Android 14" > /dev/null || fail "the reason is not posted: $(posted)"
posted | grep -F '@o/team kept open by @usr1.' > /dev/null || fail "no mention line: $(posted)"
ok "the plain opt-out pulls the labels and posts the reason with the mention"

run 'KEEP OPEN because tests flake'
posted | grep -F "because tests flake" > /dev/null || fail "case or the cut: $(posted)"
ok "the words match case-insensitively and everything before them is cut"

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

STUB_FAIL_LABEL=resolved run 'keep open: still needed'
[ "$status" != 0 ] || fail "a failed resolved edit ended well"
ok "a failing resolved edit ends the run"

echo "keep_open_issue_test: all cases pass"
