#!/usr/bin/env bash
# Proves assign_maintainer.sh offline: a stub gh records the calls. Covers: an
# issues event assigns the issue number; a pull request event assigns the pull
# request number; an empty assignee assigns nobody and says so; a missing
# number fails; a failed call is passed over. Run by `make test-tools`.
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

run() {  # assigns in $dir/calls; status, out set
  : > "$dir/calls"
  status=0
  (REPO=o/r EVENT_NAME="${P_EVENT:-pull_request_target}" ISSUE_NUM="${P_ISSUE:-}" \
    PR_NUM="${P_PR:-}" ASSIGNEE="${P_ASSIGNEE-maintainer}" CALLS="$dir/calls" \
    PATH="$dir/bin:$PATH" GH_TOKEN=x bash "$here/assign_maintainer.sh") > "$dir/out" 2>&1 || status=$?
}

P_EVENT=issues P_ISSUE=5 P_PR=9 run
[ "$status" = 0 ] || fail "issues exited $status: $(cat "$dir/out")"
grep -F "repos/o/r/issues/5/assignees" "$dir/calls" > /dev/null || fail "wrong number: $(cat "$dir/calls")"
grep -F "assignees[]=maintainer" "$dir/calls" > /dev/null || fail "no assignee: $(cat "$dir/calls")"
P_EVENT=pull_request_target P_ISSUE=5 P_PR=9 run
grep -F "repos/o/r/issues/9/assignees" "$dir/calls" > /dev/null || fail "wrong number for a pull request: $(cat "$dir/calls")"
ok "an issues event assigns the issue number and a pull request event its own"

P_ASSIGNEE='' run
[ "$status" = 0 ] || fail "an empty assignee exited $status"
[ ! -s "$dir/calls" ] || fail "an empty assignee still called GitHub: $(cat "$dir/calls")"
grep -F "nothing is assigned" "$dir/out" > /dev/null || fail "no word that nobody was assigned: $(cat "$dir/out")"
ok "an empty assignee assigns nobody and says so"

P_EVENT=issues P_ISSUE='' run
[ "$status" = 1 ] || fail "a missing number exited $status"
grep -F "the event carries no number" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
ok "an event with no number fails"

P_PR=3 STUB_FAIL=1 run
[ "$status" = 0 ] || fail "a failed call raised a fuss: exit $status"
ok "a failed call is passed over"

echo "assign_maintainer_test: all cases pass"
