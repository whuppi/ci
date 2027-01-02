#!/usr/bin/env bash
# Proves self_package.sh offline, on a copy of the two folders it reads.
#
# Covers: the fixture package's files and this repository's wrapper land in the current folder; an
# internal ref of an action in the checkout points at the local path after it;
# a checkout with no fixture fails with a message.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$here/../.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/work/ci/actions/row/fixtures" "$dir/work/ci/actions/demo" "$dir/work/ci/actions/row-setup" "$dir/work/ci/tool/ci"
cp -R "$root/actions/row/fixtures/row-package" "$dir/work/ci/actions/row/fixtures/"
cp "$here/self_package.sh" "$here/local_refs.sh" "$dir/work/ci/tool/ci/"
cp "$root/tool/ci_tool.sh" "$dir/work/ci/tool/"
cp "$root/actions/row-setup/drop_unread.sh" "$dir/work/ci/actions/row-setup/"
printf 'runs:\n  using: composite\n  steps:\n    - uses: whuppi/ci/actions/row-setup@main\n' > "$dir/work/ci/actions/demo/action.yml"

(cd "$dir/work" && bash ci/tool/ci/self_package.sh ci > "$dir/out" 2> "$dir/err") || fail "exited $?: $(cat "$dir/err")"
for f in .fvmrc pubspec.yaml Makefile tool/versions.env; do
  cmp -s "$dir/work/$f" "$root/actions/row/fixtures/row-package/$f" || fail "$f is not the fixture's"
done
cmp -s "$dir/work/tool/ci_tool.sh" "$root/tool/ci_tool.sh" || fail "tool/ci_tool.sh is not this repository's wrapper"
ok "the fixture package's four files and the wrapper of this repository are in the work folder"
grep -F "uses: ./ci/actions/row-setup" "$dir/work/ci/actions/demo/action.yml" > /dev/null || fail "the internal ref was not made local: $(cat "$dir/work/ci/actions/demo/action.yml")"
ok "an internal ref of the checkout points at the local path"

for f in vendor/engine/Cargo.toml vendor/engine/Cargo.lock vendor/engine/src/lib.rs; do
  cmp -s "$dir/work/$f" "$root/actions/row/fixtures/row-package/$f" || fail "$f is not the fixture's"
done
[ "$(git -C "$dir/work" rev-list --count HEAD)" = 1 ] || fail "the package is not one commit: $(git -C "$dir/work" log --oneline)"
git -C "$dir/work" rev-parse --verify -q HEAD:vendor/engine > /dev/null || fail "the vendored crate is not in the commit"
ok "the package is a repository with one commit that holds its vendored crate"

# A check that writes a file and then never ends, as a walk that a row's limit ends: the
# file is in the package's folder, which the row collects, before the check is over.
printf 'check-probe:\n\tmkdir -p test-results && echo shot > test-results/shot.png && false\n' > "$dir/work/ci/Makefile"
make -C "$dir/work" check-probe > /dev/null 2>&1 && fail "the probe check passed"
[ "$(cat "$dir/work/test-results/shot.png" 2>/dev/null)" = shot ] || fail "what a check wrote is not in the package's test-results/"
ok "what a check writes into test-results/ is in the package's test-results/ while it runs"

mkdir -p "$dir/empty/ci/tool/ci"
cp "$here/self_package.sh" "$here/local_refs.sh" "$dir/empty/ci/tool/ci/"
status=0
(cd "$dir/empty" && bash ci/tool/ci/self_package.sh ci > "$dir/out" 2> "$dir/err") || status=$?
[ "$status" = 1 ] || fail "a checkout with no fixture exited $status, expected 1"
grep -F "::error::self-package: no fixture package in ci" "$dir/err" > /dev/null || fail "no message: $(cat "$dir/err")"
ok "a checkout with no fixture fails with a message"

# The checkout loses the files its tool/unread.txt names: the row reads it.
mkdir -p "$dir/unread/ci/actions/row/fixtures" "$dir/unread/ci/actions/row-setup" "$dir/unread/ci/tool/ci" "$dir/unread/ci/docs"
cp -R "$root/actions/row/fixtures/row-package" "$dir/unread/ci/actions/row/fixtures/"
cp "$here/self_package.sh" "$here/local_refs.sh" "$dir/unread/ci/tool/ci/"
cp "$root/tool/ci_tool.sh" "$dir/unread/ci/tool/"
cp "$root/actions/row-setup/drop_unread.sh" "$dir/unread/ci/actions/row-setup/"
echo '# doc' > "$dir/unread/ci/docs/a.md"
mkdir -p "$dir/unread/ci/actions/demo"
printf 'runs:\n  using: composite\n  steps:\n    - uses: whuppi/ci/actions/row-setup@main\n' > "$dir/unread/ci/actions/demo/action.yml"
printf '*.md\n' > "$dir/unread/ci/tool/unread.txt"
(cd "$dir/unread/ci" && git init -q && git add -A)
(cd "$dir/unread" && bash ci/tool/ci/self_package.sh ci > "$dir/out2" 2> "$dir/err2") || fail "unread checkout exited $?: $(cat "$dir/err2")"
[ ! -e "$dir/unread/ci/docs/a.md" ] || fail "the checkout kept docs/a.md, which tool/unread.txt names"
[ -f "$dir/unread/ci/tool/unread.txt" ] || fail "the checkout lost tool/unread.txt"
ok "the checkout loses the files its tool/unread.txt names"

echo "self_package_test: all cases pass"
