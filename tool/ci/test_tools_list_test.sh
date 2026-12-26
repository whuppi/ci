#!/usr/bin/env bash
# Tests: Makefile
# Proves `make test-tools` offline: when git cannot list the tests, the target
# fails and says so, where an empty list once ran no test and passed. Every
# later step of the target is a stub that passes, so that only the list decides.
set -euo pipefail

here="$(cd "$(dirname "$0")/../.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cp "$here/Makefile" "$dir/Makefile"
mkdir -p "$dir/mac-runner" "$dir/tool/support_matrix" "$dir/tool/doc_samples"
: > "$dir/mac-runner/runner_test.py"
: > "$dir/tool/words_guard.sh"

status=0
(cd "$dir" && make test-tools DART=true) > "$dir/out" 2>&1 || status=$?
[ "$status" != 0 ] || { echo "FAIL: make test-tools passed where git lists no test: $(cat "$dir/out")" >&2; exit 1; }
grep -qF 'cannot list the tests' "$dir/out" || { echo "FAIL: the missing list is not named: $(cat "$dir/out")" >&2; exit 1; }
echo "ok: a list git cannot give fails test-tools"
echo "test_tools_list_test: all cases pass"
