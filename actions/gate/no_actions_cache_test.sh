#!/usr/bin/env bash
# Proves no_actions_cache.sh offline with a stub gh: an empty list passes, an entry fails by its key,
# and a list that cannot be read fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$CALLS"
[ "$KEYS" != broken ] || exit 1
printf '%s' "$KEYS"
STUB
chmod +x "$dir/bin/gh"

run() {  # <expected exit> <keys>
  local got=0
  KEYS="$2" CALLS="$dir/calls" REPO=o/r REF=refs/pull/5/merge PATH="$dir/bin:$PATH" \
    bash "$here/no_actions_cache.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$1" ] || fail "exit $got, wanted $1: $(cat "$dir/out")"
}

run 0 ""
grep -F 'repos/o/r/actions/caches?ref=refs/pull/5/merge' "$dir/calls" > /dev/null || fail "another list was read: $(cat "$dir/calls")"
ok "no entry of the run's own ref passes"
run 1 "setup-uv-1"
grep -F "setup-uv-1" "$dir/out" > /dev/null || fail "the key is not named"
ok "an entry fails, and its key is named"
run 1 broken
grep -F "needs actions: read" "$dir/out" > /dev/null || fail "no reason: $(cat "$dir/out")"
ok "a list that cannot be read fails"

echo "no_actions_cache_test: all cases pass"
