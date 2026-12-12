#!/usr/bin/env bash
# Proves delete_pr_caches.sh offline: a stub gh lists cache ids from a file
# and records the deletes. Covers: every id deleted and counted; one delete
# that fails (already evicted) is passed over and the rest go; an empty list
# says zero; a failed list call ends the run with a non-zero exit; a missing
# REPO or REF fails before any call. Run by `make test-tools`.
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
if [ "$1" = api ] && [ "$2" = --paginate ]; then
  [ "${STUB_LIST_FAIL:-0}" = 1 ] && exit 1
  cat "$IDS"
  exit 0
fi
if [ "$1" = api ] && [ "$2" = -X ]; then
  id="${4##*/}"
  case " ${STUB_FAIL_IDS:-} " in *" $id "*) exit 1 ;; esac
fi
exit 0
STUB
chmod +x "$dir/bin/gh"

run() {
  : > "$dir/calls"
  status=0
  (env PATH="$dir/bin:$PATH" CALLS="$dir/calls" IDS="$dir/ids" \
    REPO="${P_REPO-o/r}" REF="${P_REF-refs/pull/7/merge}" \
    "$@" bash "$here/delete_pr_caches.sh") > "$dir/out" 2>&1 || status=$?
}

# status in $status, output in $dir/out, calls in $dir/calls
printf '11\n12\n13\n' > "$dir/ids"
run
[ "$status" = 0 ] || fail "all-good run exited $status: $(cat "$dir/out")"
grep -F "deleted 3 cache entries on refs/pull/7/merge" "$dir/out" > /dev/null || fail "no count line: $(cat "$dir/out")"
n=$(grep -c "gh api -X DELETE repos/o/r/actions/caches/" "$dir/calls")
[ "$n" = 3 ] || fail "not three deletes ($n): $(cat "$dir/calls")"
ok "every id is deleted and counted"

run STUB_FAIL_IDS=12
[ "$status" = 0 ] || fail "a partial run exited $status"
grep -F "deleted 2 cache entries" "$dir/out" > /dev/null || fail "the failed delete was counted: $(cat "$dir/out")"
ok "a delete that fails is passed over and the rest go"

: > "$dir/ids"
run
[ "$status" = 0 ] || fail "an empty list exited $status"
grep -F "deleted 0 cache entries" "$dir/out" > /dev/null || fail "no zero line: $(cat "$dir/out")"
if grep -F -- "DELETE" "$dir/calls" > /dev/null; then fail "deleted with an empty list"; fi
ok "an empty list says zero and deletes nothing"

run STUB_LIST_FAIL=1
[ "$status" != 0 ] || fail "a failed list call ended well"
ok "a failed list call ends the run with a non-zero exit"

printf '11\n' > "$dir/ids"
P_REPO='' run
[ "$status" = 1 ] || fail "a missing REPO exited $status"
grep -F "REPO and REF must be set" "$dir/out" > /dev/null || fail "no message: $(cat "$dir/out")"
: > "$dir/calls"
P_REF='' run
[ "$status" = 1 ] || fail "a missing REF exited $status"
[ ! -s "$dir/calls" ] || fail "a call was made: $(cat "$dir/calls")"
ok "a missing REPO or REF fails before any call"

echo "delete_pr_caches_test: all cases pass"
