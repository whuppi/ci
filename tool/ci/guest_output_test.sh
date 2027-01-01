#!/usr/bin/env bash
# Proves guest_output.sh offline: the output sits between the stop and its end, the
# end comes also when the command fails or the script is ended, and the exit code
# is the command's. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# shaped <file>: line 1 stops the commands with a word, the last line ends it.
shaped() {
  local word
  word="$(sed -n '1s/^::stop-commands::\(ci-[0-9a-f]\{32\}\)$/\1/p' "$1")"
  [ -n "$word" ] || { cat "$1" >&2; fail "$2: no stop line with a random word"; }
  [ "$(sed -n '$p' "$1")" = "::$word::" ] || { cat "$1" >&2; fail "$2: the last line does not end the stop"; }
}

bash "$here/guest_output.sh" printf '::error::from the guest\n' > "$dir/out"
shaped "$dir/out" "a command"
grep -Fx '::error::from the guest' "$dir/out" > /dev/null || fail "the guest's line is not there"
ok "what the command writes stands between the stop and its end"

code=0
bash "$here/guest_output.sh" sh -c 'echo x >&2; exit 7' > "$dir/out" || code=$?
[ "$code" = 7 ] || fail "exit $code, expected 7"
shaped "$dir/out" "a failing command"
grep -Fx x "$dir/out" > /dev/null || fail "the error output is not there"
ok "a failing command keeps its exit code, and the end is printed"

bash "$here/guest_output.sh" printf 'no newline' > "$dir/out"
shaped "$dir/out" "a last line with no new line"
ok "the end stands on a line of its own"

bash "$here/guest_output.sh" true > "$dir/a"
bash "$here/guest_output.sh" true > "$dir/b"
[ "$(sed -n 1p "$dir/a")" != "$(sed -n 1p "$dir/b")" ] || fail "the word is the same twice"
ok "each run takes a new word"

# Ended from outside, as a limit does: the group gets TERM.
# A file of its own: one with text in it already would end the job before it started.
set -m
bash "$here/guest_output.sh" sleep 30 > "$dir/ended" 2>&1 &
job=$!
# Wait for the stop line, so the end is sent to the script and not to the shell that starts it.
end=$((SECONDS + 30))
while [ ! -s "$dir/ended" ]; do [ "$SECONDS" -lt "$end" ] || fail "no stop line"; done
kill -TERM -- -"$job" 2> /dev/null || fail "the job could not be ended"
wait "$job" || true
shaped "$dir/ended" "an ended command"
ok "a command that is ended still ends the stop"
echo "guest_output_test: all cases pass"
