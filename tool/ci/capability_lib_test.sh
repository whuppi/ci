#!/usr/bin/env bash
# Proves capability_lib.sh offline: ci_root names the repository root from the
# library's own place, as_root reads the prefix from an override and defaults to
# sudo, write_result appends key=value lines to the file RESULT_FILE names and
# does nothing without it, and a value of several lines gets the delimiter form.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
lib="$here/capability_lib.sh"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# shellcheck source=/dev/null
source "$lib"

[ "$(ci_root)" = "$root" ] || fail "ci_root printed '$(ci_root)', expected '$root'"
ok "ci_root is the repository root"

mkdir -p "$dir/copy/tool/ci"
cp "$lib" "$dir/copy/tool/ci/"
got="$(bash -c 'source "$1"; ci_root' _ "$dir/copy/tool/ci/capability_lib.sh")"
[ "$got" = "$(cd "$dir/copy" && pwd)" ] || fail "ci_root of a copy printed '$got'"
ok "ci_root follows the library to wherever it lies"

unset DEMO_AS_ROOT
[ "$(as_root DEMO)" = sudo ] || fail "the default prefix is not sudo"
ok "as_root defaults to sudo"

export DEMO_AS_ROOT=""
[ -z "$(as_root DEMO)" ] || fail "an empty override did not give an empty prefix"
ok "as_root: an override that is set and empty runs the command as the caller"

export DEMO_AS_ROOT="doas -n"
[ "$(as_root DEMO)" = "doas -n" ] || fail "the override was not read"
ok "as_root reads <CAPABILITY>_AS_ROOT"
unset DEMO_AS_ROOT

export RESULT_FILE="$dir/out"
: > "$RESULT_FILE"
write_result version 1.2.3
write_result path "/a b/c"
[ "$(cat "$RESULT_FILE")" = "$(printf 'version=1.2.3\npath=/a b/c')" ] || fail "result lines wrong: $(cat "$RESULT_FILE")"
ok "write_result appends key=value lines"

: > "$RESULT_FILE"
write_result paths "$(printf 'one\ntwo')"
want="$(printf 'paths<<__RESULT_paths__\none\ntwo\n__RESULT_paths__')"
[ "$(cat "$RESULT_FILE")" = "$want" ] || fail "multi-line result wrong: $(cat "$RESULT_FILE")"
ok "write_result gives a value of several lines the delimiter form"

: > "$RESULT_FILE"
write_result empty ""
[ "$(cat "$RESULT_FILE")" = "empty=" ] || fail "an empty value gave: $(cat "$RESULT_FILE")"
ok "write_result keeps a key with an empty value"

unset RESULT_FILE
write_result a b
[ ! -e "$dir/a" ] || fail "something was written without RESULT_FILE"
ok "write_result does nothing when RESULT_FILE is unset"

echo "capability_lib_test: all cases pass"
