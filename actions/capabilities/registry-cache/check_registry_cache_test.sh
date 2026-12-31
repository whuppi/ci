#!/usr/bin/env bash
# Proves check_registry_cache.sh offline, with the stub fixtures/oras in place of oras: it passes on
# a store that keeps what it is given, and fails on one that tears an archive, with no oras, and when
# its registry never listens.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin" "$dir/store" "$dir/slow"
cp "$here/fixtures/oras" "$dir/bin/oras"
printf '#!/usr/bin/env bash\nexec sleep 60\n' > "$dir/slow/python3"
chmod +x "$dir/bin/oras" "$dir/slow/python3"

run() {  # <expected exit> <PATH> [VAR=value...]
  local want="$1" path="$2" got=0
  shift 2
  env PATH="$path" ORAS_STORE="$dir/store" "$@" bash "$here/check_registry_cache.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || fail "exit $got, wanted $want: $(cat "$dir/out")"
}

run 0 "$dir/bin:$PATH"
grep -F 'the save and the restore are right' "$dir/out" > /dev/null || fail "no last line: $(cat "$dir/out")"
ok "a store that keeps what it is given passes"

run 1 "$dir/bin:$PATH" ORAS_FAIL=torn-pull
grep -F "::error::registry-cache: the same key gave hit ''" "$dir/out" > /dev/null || fail "torn: $(cat "$dir/out")"
ok "a store that tears an archive fails the check"

run 1 "$dir/slow:$dir/bin:$PATH" REGISTRY_CACHE_SERVER_LIMIT=1
grep -F "did not succeed in 1 seconds" "$dir/out" > /dev/null || fail "slow: $(cat "$dir/out")"
ok "a registry that never listens fails the check at its limit"

if ! PATH=/usr/bin:/bin command -v oras > /dev/null; then
  run 1 /usr/bin:/bin
  grep -F "oras is not on PATH" "$dir/out" > /dev/null || fail "no oras: $(cat "$dir/out")"
  ok "a machine with no oras fails the check"
fi

echo "check_registry_cache_test: all cases pass"
