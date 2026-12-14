#!/usr/bin/env bash
# Proves check_classes.sh offline, with the output given by hand.
#
# The check decides one thing: the run's classes are a JSON array of text
# whose first two classes are base and portability, or, when the action said
# unread: true, the empty array. Covers: the two classes alone and with more
# after them pass; an array that lacks portability, begins with another
# class, holds a longer word, is not JSON, is not an array, holds a number,
# is empty or is unset fails; an empty array passes only with the unread flag
# true; classes with the flag true fail; a flag that is not true or false fails.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# run <classes> [unread]: sets $status; output in $dir/out, $dir/err.
run() {
  status=0
  RUN_CLASSES_CLASSES="$1" RUN_CLASSES_UNREAD="${2:-false}" \
    bash "$here/check_classes.sh" > "$dir/out" 2> "$dir/err" || status=$?
}

expect_error() {  # <case> <words the error must hold>
  [ "$status" = 1 ] || fail "$1 exited $status, expected 1"
  grep -F "::error::run-classes: " "$dir/err" | grep -F -- "$2" > /dev/null || fail "$1: the error lacks '$2': $(cat "$dir/err")"
}

run '["base","portability"]'
[ "$status" = 0 ] || fail "base and portability exited $status: $(cat "$dir/err")"
grep -F "classes: [\"base\",\"portability\"]" "$dir/out" > /dev/null || fail "the classes are not printed: $(cat "$dir/out")"
ok "base and portability pass, and the classes are printed"

run '["base","portability","pair-wise","ahead"]'
[ "$status" = 0 ] || fail "all four exited $status: $(cat "$dir/err")"
ok "all four classes pass"

run '["base","portability","ahead"]'
[ "$status" = 0 ] || fail "three classes exited $status: $(cat "$dir/err")"
ok "classes that add ahead after the two pass"

run '["base"]'
expect_error "no portability" "the run's classes must continue with portability, the action said '[\"base\"]'"
ok "classes without portability fail"

run '["portability","base"]'
expect_error "another class first" "the action said '[\"portability\",\"base\"]'"
ok "classes that begin with another class fail"

run '[]'
expect_error "an empty array" "must begin with base, the action said '[]'"
ok "an empty array fails"

run '["base","portability-extra"]'
expect_error "a longer word" "the action said '[\"base\",\"portability-extra\"]'"
ok "a class that only begins with the letters of portability fails"

run 'not json'
expect_error "text that is not JSON" "the classes are not a JSON array of text"
ok "text that is not JSON fails"

run '{"a":"b"}'
expect_error "an object" "the classes are not a JSON array of text"
ok "a JSON object fails"

run '["base",1]'
expect_error "a number in the array" "the classes are not a JSON array of text"
ok "a number in the array fails"

run ""
expect_error "an empty output" "the classes are not a JSON array of text"
ok "an empty output fails"

run '[]' true
[ "$status" = 0 ] || fail "an unread run's empty array exited $status: $(cat "$dir/err")"
grep -F "the run is unread, so it takes no class" "$dir/out" > /dev/null || fail "the unread run is not said: $(cat "$dir/out")"
ok "an empty array passes when the run is unread"

run '[]' false
expect_error "an empty array that is not unread" "must begin with base, the action said '[]'"
ok "an empty array fails when the run is not unread"

run '[]'
expect_error "an empty array with no unread flag" "must begin with base, the action said '[]'"
ok "an empty array fails when no unread flag is given"

run '["base","portability"]' true
expect_error "an unread run with classes" "the run is unread, so its classes must be []"
ok "classes fail when the run is said to be unread"

run '[]' yes
expect_error "an unread flag that is not true or false" "the unread flag must be true or false, the action said 'yes'"
ok "an unread flag that is not true or false fails"

echo "check_classes_test: all cases pass"
