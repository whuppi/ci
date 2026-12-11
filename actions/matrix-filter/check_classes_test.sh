#!/usr/bin/env bash
# Proves check_classes.sh offline, with the two outputs given by hand.
#
# The check decides two things: a base row runs, and the classes begin with
# base and portability as whole words. Covers: the two classes alone and with
# more after them pass; a row that does not match fails; classes that lack
# portability, begin with another class, or only begin with the letters of
# portability fail; an empty output fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# run <match> <classes>: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  MATRIX_FILTER_MATCH="$1" MATRIX_FILTER_CLASSES="$2" \
    bash "$here/check_classes.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

expect_error() {  # <case> <words the error must hold>
  [ "$status" = 1 ] || fail "$1 exited $status, expected 1"
  grep -F "::error::matrix-filter: " "$dir/err" | grep -F -- "$2" > /dev/null || fail "$1: the error lacks '$2': $(cat "$dir/err")"
}

run true "base portability"
[ "$status" = 0 ] || fail "base portability exited $status: $(cat "$dir/err")"
grep -F "classes: base portability" "$dir/out" > /dev/null || fail "the classes are not printed: $(cat "$dir/out")"
ok "base and portability pass, and the classes are printed"

run true "base portability pair-wise ahead"
[ "$status" = 0 ] || fail "all four exited $status: $(cat "$dir/err")"
ok "all four classes pass"

run false "base portability"
expect_error "a row that does not run" "a base row must run (match true), the action said 'false'"
ok "a base row that does not match fails"

run true "base"
expect_error "no portability" "the run's classes must begin with 'base portability', the action said 'base'"
ok "classes without portability fail"

run true "pair-wise base portability"
expect_error "another class first" "the action said 'pair-wise base portability'"
ok "classes that begin with another class fail"

run true "base portability-extra"
expect_error "a longer word" "the action said 'base portability-extra'"
ok "a class that only begins with the letters of portability fails"

run "" ""
expect_error "empty outputs" "a base row must run (match true), the action said ''"
ok "empty outputs fail"

echo "check_classes_test: all cases pass"
