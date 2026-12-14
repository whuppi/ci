#!/usr/bin/env bash
# Tests: tool/ci/lifecycle_names.sh
# Proves lifecycle_names.sh prints the three labels of the auto-close lifecycle
# by their roles in tool/labels.json, one key=name line each. Offline. Run by
# `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
fail() { echo "FAIL: $1" >&2; exit 1; }

out="$(bash "$here/lifecycle_names.sh")" || fail "the script exited non-zero"
want='fixed=fix-released
kept=kept-open
stale=bot-closing-soon'
[ "$out" = "$want" ] || fail "got '$out', want '$want'"
echo "ok: the three labels come by role: fixed, kept and stale"

echo "lifecycle_names_test: all cases pass"
