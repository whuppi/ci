#!/usr/bin/env bash
# Proves self_package.sh offline, on a copy of the two folders it reads.
#
# Covers: the four files of the fixture package land in the current folder; an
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

mkdir -p "$dir/work/ci/actions/make-target/fixtures" "$dir/work/ci/actions/demo" "$dir/work/ci/tool/ci"
cp -R "$root/actions/make-target/fixtures/row-package" "$dir/work/ci/actions/make-target/fixtures/"
cp "$here/self_package.sh" "$here/local_refs.sh" "$dir/work/ci/tool/ci/"
printf 'runs:\n  using: composite\n  steps:\n    - uses: whuppi/ci/actions/setup@main\n' > "$dir/work/ci/actions/demo/action.yml"

(cd "$dir/work" && bash ci/tool/ci/self_package.sh ci > "$dir/out" 2> "$dir/err") || fail "exited $?: $(cat "$dir/err")"
for f in .fvmrc pubspec.yaml Makefile tool/versions.env; do
  cmp -s "$dir/work/$f" "$root/actions/make-target/fixtures/row-package/$f" || fail "$f is not the fixture's"
done
ok "the fixture package's four files are in the work folder"
grep -F "uses: ./ci/actions/setup" "$dir/work/ci/actions/demo/action.yml" > /dev/null || fail "the internal ref was not made local: $(cat "$dir/work/ci/actions/demo/action.yml")"
ok "an internal ref of the checkout points at the local path"

mkdir -p "$dir/empty/ci/tool/ci"
cp "$here/self_package.sh" "$here/local_refs.sh" "$dir/empty/ci/tool/ci/"
status=0
(cd "$dir/empty" && bash ci/tool/ci/self_package.sh ci > "$dir/out" 2> "$dir/err") || status=$?
[ "$status" = 1 ] || fail "a checkout with no fixture exited $status, expected 1"
grep -F "::error::self-package: no fixture package in ci" "$dir/err" > /dev/null || fail "no message: $(cat "$dir/err")"
ok "a checkout with no fixture fails with a message"

echo "self_package_test: all cases pass"
