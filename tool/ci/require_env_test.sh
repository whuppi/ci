#!/usr/bin/env bash
# Proves require_env.sh offline.
#
# Covers: a set variable passes in silence; an empty one and an unset one fail
# with the caller's message as an error line; a wrong number of arguments is a
# usage error.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

status=0
A_TOKEN=x bash "$here/require_env.sh" A_TOKEN "the token is missing" > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 0 ] && [ ! -s "$dir/err" ] || fail "a set variable exited $status: $(cat "$dir/err")"
ok "a set variable passes in silence"

for how in empty unset; do
  status=0
  if [ "$how" = empty ]; then
    A_TOKEN="" bash "$here/require_env.sh" A_TOKEN "the token is missing" > "$dir/out" 2> "$dir/err" || status=$?
  else
    env -u A_TOKEN bash "$here/require_env.sh" A_TOKEN "the token is missing" > "$dir/out" 2> "$dir/err" || status=$?
  fi
  [ "$status" = 1 ] || fail "an $how variable exited $status, expected 1"
  [ "$(cat "$dir/err")" = "::error::the token is missing" ] || fail "the message for an $how variable is: $(cat "$dir/err")"
done
ok "an empty and an unset variable fail with the caller's message"

status=0
bash "$here/require_env.sh" A_TOKEN > "$dir/out" 2> "$dir/err" || status=$?
[ "$status" = 2 ] || fail "one argument exited $status, expected 2"
ok "a wrong number of arguments is a usage error"

echo "require_env_test: all cases pass"
