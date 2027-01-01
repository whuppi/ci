#!/usr/bin/env bash
# Proves check_source.sh offline: nothing asked passes, a good source on a machine
# row passes, and a bad name, a short or foreign commit, a bad folder and a row with
# no machine are refused. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

sha=0123456789abcdef0123456789abcdef01234567

# run <expected exit> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  env -i PATH="$PATH" "$@" bash "$here/check_source.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for: $*"; }
}
has() { grep -F -- "$1" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "output lacks: $1"; }; }

run 0
run 0 ROW_SOURCE_REPOSITORY=acme/pkg.dart ROW_SOURCE_COMMIT="$sha" ROW_MACOS_VM=x64
run 0 ROW_SOURCE_REPOSITORY=acme/pkg ROW_SOURCE_COMMIT="$sha" ROW_MACOS_VM=x64 ROW_SOURCE_FOLDER=ci
ok "nothing asked passes, and a good source on a machine row"
run 1 ROW_SOURCE_REPOSITORY='acme/pkg;rm' ROW_SOURCE_COMMIT="$sha" ROW_MACOS_VM=x64
has "not owner/name"
run 1 ROW_SOURCE_REPOSITORY=../x ROW_SOURCE_COMMIT="$sha" ROW_MACOS_VM=x64
run 1 ROW_SOURCE_REPOSITORY=acme/pkg ROW_SOURCE_COMMIT=main ROW_MACOS_VM=x64
has "forty hex digits"
run 1 ROW_SOURCE_REPOSITORY=acme/pkg ROW_SOURCE_COMMIT="${sha:0:39}" ROW_MACOS_VM=x64
run 1 ROW_SOURCE_REPOSITORY=acme/pkg ROW_MACOS_VM=x64
run 1 ROW_SOURCE_COMMIT="$sha" ROW_MACOS_VM=x64
run 1 ROW_SOURCE_REPOSITORY=acme/pkg ROW_SOURCE_COMMIT="$sha" ROW_MACOS_VM=x64 ROW_SOURCE_FOLDER=../out
has "source-folder"
ok "a bad repository, commit or folder is refused"
run 1 ROW_SOURCE_REPOSITORY=acme/pkg ROW_SOURCE_COMMIT="$sha"
has "boots none"
ok "a row with no machine fetches no source"
echo "check_source_test: all cases pass"
