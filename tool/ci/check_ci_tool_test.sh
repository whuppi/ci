#!/usr/bin/env bash
# Proves check_ci_tool.sh offline: the checkout and the package are two trees
# built in a temporary folder. Covers: the copy at the pinned release matching
# passes; a differing copy fails with an ::error naming the file and the copy
# command; a missing copy fails the same way; a checkout that lacks the wrapper
# fails. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

check() {  # runs from $dir/w; the exit status lands in $status
  status=0
  (cd "$dir/w" && CI_CHECKOUT="$dir/ci" bash "$here/check_ci_tool.sh") > "$dir/out" 2>&1 || status=$?
}

mkdir -p "$dir/w/tool" "$dir/ci/tool"
printf '#!/usr/bin/env bash\n# the wrapper at the pinned release\n' > "$dir/ci/tool/ci_tool.sh"

cp "$dir/ci/tool/ci_tool.sh" "$dir/w/tool/ci_tool.sh"
check
[ "$status" = 0 ] || fail "a matching copy exited $status: $(cat "$dir/out")"
grep -F "✓ tool/ci_tool.sh matches whuppi/ci at the pinned release" "$dir/out" > /dev/null || fail "no pass line: $(cat "$dir/out")"
ok "a copy matching the pinned release passes"

printf '#!/usr/bin/env bash\n# an older wrapper\n' > "$dir/w/tool/ci_tool.sh"
check
[ "$status" = 1 ] || fail "a differing copy exited $status: $(cat "$dir/out")"
grep -F "::error file=tool/ci_tool.sh::tool/ci_tool.sh differs from whuppi/ci at the pinned release. Copy it from the tag: cp " "$dir/out" > /dev/null || fail "no drift line: $(cat "$dir/out")"
ok "a differing copy fails naming the file and the copy command"

rm "$dir/w/tool/ci_tool.sh"
check
[ "$status" = 1 ] || fail "a missing copy exited $status: $(cat "$dir/out")"
grep -F "::error file=tool/ci_tool.sh::tool/ci_tool.sh is missing. Copy it from the release this package pins" "$dir/out" > /dev/null || fail "no missing line: $(cat "$dir/out")"
ok "a missing copy fails naming the migration"

cp "$dir/ci/tool/ci_tool.sh" "$dir/w/tool/ci_tool.sh"
rm "$dir/ci/tool/ci_tool.sh"
check
[ "$status" = 1 ] || fail "a checkout without the wrapper exited $status: $(cat "$dir/out")"
grep -F "is missing: the checkout is not whuppi/ci at its pinned release" "$dir/out" > /dev/null || fail "no checkout line: $(cat "$dir/out")"
ok "a checkout without the wrapper fails"

echo "check_ci_tool_test: all cases pass"
