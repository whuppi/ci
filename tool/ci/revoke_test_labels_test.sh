#!/usr/bin/env bash
# Proves revoke_test_labels.sh offline: a stub gh records deletes and comments.
# Covers: each of the four test labels present is deleted; a label that is not
# a test one is left; several test labels go in one comment that names exactly
# them; no test label means no delete and no comment; an array that holds no
# labels is quiet; a failed call is passed over. Run by `make test-tools`.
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

run() {  # LABELS from the caller; status, calls, out set
  : > "$dir/calls"
  status=0
  (REPO=o/r PR=7 LABELS="$1" CALLS="$dir/calls" PATH="$dir/bin:$PATH" \
    GH_TOKEN=x bash "$here/revoke_test_labels.sh") > "$dir/out" 2>&1 || status=$?
}

run '["test-base","bug"]'
[ "$status" = 0 ] || fail "test-base exited $status: $(cat "$dir/out")"
grep -F "labels/test-base -X DELETE" "$dir/calls" > /dev/null || fail "no delete: $(cat "$dir/calls")"
grep -F "Removed \`test-base\`: new commits were pushed. To run its rows on them, add the label again, then re-run all jobs of the checks run once it has ended." "$dir/calls" > /dev/null || fail "no notice: $(cat "$dir/calls")"
if grep -F -- "labels/bug -X DELETE" "$dir/calls" > /dev/null; then fail "a non-test label was taken off"; fi
ok "a test label is taken off and the comment names it; a plain label is left"

run '["test-pairwise","test-ahead","test-all","feature"]'
for l in test-pairwise test-ahead test-all; do
  grep -F "labels/$l -X DELETE" "$dir/calls" > /dev/null || fail "no delete for $l: $(cat "$dir/calls")"
done
grep -F "Removed \`test-ahead\` \`test-all\` \`test-pairwise\`: new commits were pushed. To run its rows on them, add the label again, then re-run all jobs of the checks run once it has ended." "$dir/calls" > /dev/null || fail "the comment does not name all three: $(cat "$dir/calls")"
ok "all present test labels go in one comment that names exactly them"

run '["bug","docs"]'
[ "$status" = 0 ] || fail "no test label exited $status"
[ ! -s "$dir/calls" ] || fail "a call was made: $(cat "$dir/calls")"
run '[]'
[ ! -s "$dir/calls" ] || fail "an empty array made a call: $(cat "$dir/calls")"
ok "no test label means no delete and no comment"

STUB_FAIL=1 run '["test-all"]'
[ "$status" = 0 ] || fail "a failed call raised a fuss: exit $status"
ok "a failed call is passed over"

echo "revoke_test_labels_test: all cases pass"
