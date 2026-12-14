#!/usr/bin/env bash
# Proves fix_released_arm.sh offline: a stub gh serves the release and comment
# JSON, and the real jq filters it. Covers: a comment naming a stable release
# keeps the label and posts the notice with the window; a v-prefixed tag and a
# version followed by a full stop both match; a prerelease, a draft, a version
# that only starts with a stable one (6.0.90, 6.0.9-beta, 16.0.9) and a comment
# with no version take the label off with one comment; the window is the sum of
# the two inputs; a window input that is not a whole number stops before any
# call. Run by `make test-tools`.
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
if [ "$1" = api ]; then
  case "$2" in
    */releases) cat "$RELEASES" ;;
    */comments) cat "$COMMENTS" ;;
    *) exit 1 ;;
  esac
  exit 0
fi
if [ "$1" = issue ] && [ "$2" = comment ]; then printf '%s' "$7" > "$BODYFILE"; exit 0; fi
STUB
chmod +x "$dir/bin/gh"

# run <releases json> <comments json> [days before] [days after]
run() {
  printf '%s' "$1" > "$dir/releases.json"
  printf '%s' "$2" > "$dir/comments.json"
  : > "$dir/calls"
  : > "$dir/body"
  status=0
  (REPO=o/r NUM=5 DAYS_BEFORE_REMINDER="${3-4}" DAYS_AFTER_REMINDER="${4-3}" \
    RELEASES="$dir/releases.json" COMMENTS="$dir/comments.json" \
    CALLS="$dir/calls" BODYFILE="$dir/body" PATH="$dir/bin:$PATH" GH_TOKEN=x \
    bash "$here/fix_released_arm.sh") > "$dir/out" 2>&1 || status=$?
}
release() { printf '[{"tag_name":"%s","prerelease":%s,"draft":%s}]' "$1" "$2" "$3"; }
# comment <body> is a maintainer's; reporter and bot take the author and the type.
comment() { printf '[{"body":"%s","author_association":"MEMBER","user":{"type":"User"}}]' "$1"; }
by() { printf '[{"body":"%s","author_association":"%s","user":{"type":"%s"}}]' "$2" "$3" "$4"; }
taken() { grep -F "issue edit 5 --repo o/r --remove-label fix-released" "$dir/calls" > /dev/null || fail "$1: the label stayed: $(cat "$dir/calls")"; }

run "$(release v6.0.9 false false)" "$(comment 'pdf_manipulator: ^6.0.9 is out, give it a try')"
[ "$status" = 0 ] || fail "a stable version exited $status: $(cat "$dir/out")"
! grep -F "remove-label" "$dir/calls" > /dev/null || fail "a stable version took the label off: $(cat "$dir/calls")"
grep -F "Marked fix-released: closes after 7 days without a reply." "$dir/body" > /dev/null || fail "no notice with the window: $(cat "$dir/body")"
ok "a comment naming a stable release keeps the label and posts the notice with the window"

run "$(release v6.0.9 false false)" "$(comment 'fixed in 6.0.9.')"
! grep -F "remove-label" "$dir/calls" > /dev/null || fail "a version at a full stop was refused: $(cat "$dir/calls")"
ok "a version followed by a full stop matches"

run "$(release v6.1.0 true false)" "$(comment 'try 6.1.0 now')"
taken "a prerelease"
grep -F "Taken off fix-released" "$dir/body" > /dev/null || fail "no reason posted: $(cat "$dir/body")"
ok "a prerelease never keeps the label"

run "$(release v6.2.0 false true)" "$(comment 'try 6.2.0 now')"
taken "a draft"
ok "a draft release does not count"

run "$(release v6.0.9 false false)" "$(comment 'you need 6.0.90 for this')"
taken "6.0.90"
ok "a longer version does not match a shorter stable one"

run "$(release v6.0.9 false false)" "$(comment 'the beta 6.0.9-beta fixes it')"
taken "6.0.9-beta"
ok "a prerelease suffix does not match the stable version"

run "$(release v6.0.9 false false)" "$(comment 'the fix is in 16.0.9')"
taken "16.0.9"
ok "a longer leading number does not match"

run "$(release v6.0.9 false false)" "$(comment 'the fix is in soon')"
taken "no version"
grep -F "say which stable release carries the fix" "$dir/body" > /dev/null || fail "the removal comment is not the one: $(cat "$dir/body")"
ok "a comment with no version takes the label off with one comment"

run "$(release v6.0.9 false false)" "$(comment 'ok')"
taken "no release match"
[ "$(grep -vc ' api ' "$dir/calls")" = 2 ] || fail "more than the removal and the comment: $(cat "$dir/calls")"
ok "a removal makes one label edit and one comment"

run "$(release v6.0.9 false false)" "$(by x 'fixed in 6.0.9, try it' CONTRIBUTOR User)"
taken "a reporter's comment"
ok "a reporter's comment naming a stable release does not keep the label"

run "$(release v6.0.9 false false)" "$(by x 'fixed in 6.0.9, try it' NONE User)"
taken "a commenter with no association"
ok "a comment from a user with no association does not keep the label"

run "$(release v6.0.9 false false)" "$(by x 'fixed in 6.0.9 by the bot' NONE Bot)"
! grep -F "remove-label" "$dir/calls" > /dev/null || fail "a bot's comment was refused: $(cat "$dir/calls")"
ok "a bot's comment naming a stable release keeps the label"

for assoc in OWNER MEMBER COLLABORATOR; do
  run "$(release v6.0.9 false false)" "$(by x 'fixed in 6.0.9' "$assoc" User)"
  ! grep -F "remove-label" "$dir/calls" > /dev/null || fail "a $assoc comment was refused: $(cat "$dir/calls")"
done
ok "a comment by an owner, a member or a collaborator keeps the label"

run "$(release v6.0.9 false false)" "$(comment 'fixed in 6.0.9')" 2 9
grep -F "closes after 11 days without a reply." "$dir/body" > /dev/null || fail "the window is not the sum: $(cat "$dir/body")"
ok "the window in the notice is the sum of the two inputs"

run "$(release v6.0.9 false false)" "$(comment 'fixed in 6.0.9')" 4 x
[ "$status" != 0 ] || fail "a window input that is not a number ended well"
[ ! -s "$dir/calls" ] || fail "a bad input still called GitHub: $(cat "$dir/calls")"
ok "a window input that is not a whole number stops before any call"

echo "fix_released_arm_test: all cases pass"
