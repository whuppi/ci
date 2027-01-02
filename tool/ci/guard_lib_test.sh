#!/usr/bin/env bash
# Proves guard_lib.sh offline, on a guest whose shell's start file prints workflow
# commands on both streams before every command, as a package's ~/.zshenv can: in the
# step's log each stands between stop-commands and its end, and a caller that captures
# or redirects gets the guest's words as they are, with no line of the guard.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/ssh" <<'STUB'
#!/usr/bin/env bash
echo "::error::from the guest's start file"
echo "::add-mask::on the error stream" >&2
eval "$1"
STUB
chmod +x "$dir/bin/ssh"

cat > "$dir/step.sh" <<'STEP'
set -euo pipefail
source "$LIB/guard_lib.sh"
echo "before"
guarded ssh 'echo shown'
said="$(guarded ssh 'echo 7' 2> /dev/null)"
printf '%s\n' "$said" > "$OUT/captured"
guarded ssh 'echo binary' > "$OUT/redirected" 2> /dev/null
echo "::error::ci's own"
code=0
guarded ssh 'exit 3' > /dev/null 2>&1 || code=$?
echo "code $code"
STEP
PATH="$dir/bin:$PATH" LIB="$here" OUT="$dir" bash "$dir/step.sh" > "$dir/log" 2> "$dir/errlog" || fail "the step failed: $(cat "$dir/log" "$dir/errlog")"

# outside <file>: the lines of it that a runner reads as commands.
outside() {
  awk '/^::stop-commands::/ { split($0, a, "::"); end = "::" a[3] "::"; stopped = 1; next }
       stopped && $0 == end { stopped = 0; next }
       !stopped' "$1"
}
[ "$(outside "$dir/log" | grep -c '^::' || true)" = 1 ] || { cat "$dir/log" >&2; fail "a line of the guest is a command in the log"; }
outside "$dir/log" | grep -Fx "::error::ci's own" > /dev/null || fail "ci's own command did not stand outside the guard"
[ -z "$(outside "$dir/errlog")" ] || { cat "$dir/errlog" >&2; fail "the guest's error stream reached the step's own"; }
grep -Fx "::add-mask::on the error stream" "$dir/log" > /dev/null || fail "the error stream is not in the guarded log"
grep -Fx shown "$dir/log" > /dev/null || fail "the command's words are not shown"
ok "what the guest says in the log, on both streams, is no command"
[ "$(cat "$dir/captured")" = "$(printf "::error::from the guest's start file\n7")" ] || { cat "$dir/captured" >&2; fail "a captured answer holds other lines than the guest's"; }
[ "$(cat "$dir/redirected")" = "$(printf "::error::from the guest's start file\nbinary")" ] || { cat "$dir/redirected" >&2; fail "a redirected stream holds other lines"; }
ok "a caller that captures or redirects gets the guest's bytes and no line of the guard"
grep -Fx "code 3" "$dir/log" > /dev/null || fail "the command's exit code is lost"
ok "the exit code is the command's"

# A process that a step leaves behind with an output of its own holds the step's output open
# for nobody: a reader of it (ssh) ends when the step does. Started plainly and through
# guarded.
cat > "$dir/leave.sh" <<'STEP'
set -euo pipefail
source "$LIB/guard_lib.sh"
sleep 60 > /dev/null 2>&1 < /dev/null &
echo "$!" > "$OUT/left"
guarded bash -c 'sleep 60 > /dev/null 2>&1 < /dev/null & echo "$!" > "$OUT/left-guarded"'
STEP
started=$SECONDS
PATH="$dir/bin:$PATH" LIB="$here" OUT="$dir" bash "$dir/leave.sh" 2>&1 | cat > "$dir/log3"
took=$((SECONDS - started))
kill "$(cat "$dir/left")" "$(cat "$dir/left-guarded")" 2> /dev/null || fail "the processes left behind had already ended after $took s"
ok "a process left behind with its own output does not hold the step's: the reader ended after $took s"

# The standard output is the caller's and the error stream still the step's: the guard's two
# lines go to the error stream.
cat > "$dir/half.sh" <<'STEP'
set -euo pipefail
source "$LIB/guard_lib.sh"
guarded ssh 'echo 9' > "$OUT/half"
STEP
PATH="$dir/bin:$PATH" LIB="$here" OUT="$dir" bash "$dir/half.sh" > "$dir/log2" 2> "$dir/errlog2" || fail "the half-redirected step failed: $(cat "$dir/log2" "$dir/errlog2")"
[ -z "$(outside "$dir/errlog2")" ] || { cat "$dir/errlog2" >&2; fail "the guest's error stream is a command"; }
grep -Fx "::add-mask::on the error stream" "$dir/errlog2" > /dev/null || fail "the error stream is lost"
[ ! -s "$dir/log2" ] || fail "a line of the guard is on the redirected step's output: $(cat "$dir/log2")"
[ "$(cat "$dir/half")" = "$(printf "::error::from the guest's start file\n9")" ] || fail "the redirected stream holds other lines: $(cat "$dir/half")"
ok "with only the error stream in the log, it is guarded there and the captured stream is untouched"
# A stream led into the step's other one while the first is captured: the words reach the
# log by a stream that is not their own twin, and are guarded there all the same.
cat > "$dir/cross.sh" <<'STEP'
set -euo pipefail
source "$LIB/guard_lib.sh"
exec 3>&1
said="$(guarded ssh 'echo 8' 2>&3)"
printf '%s\n' "$said" > "$OUT/cross-captured"
guarded ssh 'echo 6' 1>&2 2> "$OUT/cross-err"
STEP
PATH="$dir/bin:$PATH" LIB="$here" OUT="$dir" bash "$dir/cross.sh" > "$dir/log4" 2> "$dir/errlog4" || fail "the crossed step failed: $(cat "$dir/log4" "$dir/errlog4")"
[ -z "$(outside "$dir/log4" | grep '^::' || true)" ] || { cat "$dir/log4" >&2; fail "an error stream led into the output is a command there"; }
grep -Fx "::add-mask::on the error stream" "$dir/log4" > /dev/null || fail "the error stream led into the output is lost"
[ -z "$(outside "$dir/errlog4" | grep '^::' || true)" ] || { cat "$dir/errlog4" >&2; fail "an output led into the error stream is a command there"; }
grep -Fx "6" "$dir/errlog4" > /dev/null || fail "the output led into the error stream is lost"
[ "$(cat "$dir/cross-captured")" = "$(printf "::error::from the guest's start file\n8")" ] || fail "the captured output holds other lines: $(cat "$dir/cross-captured")"
ok "a stream led into the step's other one is guarded there"

# Both streams the caller's own: no line of the guard anywhere, and none on /dev/null's
# account, which is what a stream read from the wrong descriptor would answer.
cat > "$dir/away.sh" <<'STEP'
set -euo pipefail
source "$LIB/guard_lib.sh"
guarded ssh 'echo 5' > "$OUT/away-out" 2> "$OUT/away-err"
STEP
PATH="$dir/bin:$PATH" LIB="$here" OUT="$dir" bash "$dir/away.sh" > "$dir/log5" 2> /dev/null || fail "the step with both streams redirected failed"
[ "$(cat "$dir/away-out")" = "$(printf "::error::from the guest's start file\n5")" ] || fail "the redirected output holds other lines: $(cat "$dir/away-out")"
[ "$(cat "$dir/away-err")" = "::add-mask::on the error stream" ] || fail "the redirected error stream holds other lines: $(cat "$dir/away-err")"
[ ! -s "$dir/log5" ] || fail "the guard wrote to the log for streams that are not in it: $(cat "$dir/log5")"
ok "with both streams redirected, no line of the guard is written"

# A stream that cannot be read ends the script, before a word of a guest is shown.
mkdir "$dir/deaf-bin"
cat > "$dir/deaf-bin/stat" <<'STUB'
#!/usr/bin/env bash
case "${DEAF:-}" in
  at-read-empty) exit 0 ;;
  at-read-failing) exit 1 ;;
esac
[ ! -e "$OUT/went-deaf" ] || exit 1
exec "$REAL_STAT" "$@"
STUB
chmod +x "$dir/deaf-bin/stat"
cat > "$dir/blind.sh" <<'STEP'
set -uo pipefail
source "$LIB/guard_lib.sh"
echo "the library is read"
[ "${DEAF:-}" != at-call ] || touch "$OUT/went-deaf"
[ "${CLOSE:-}" != at-call ] || exec 2>&-
guarded ssh 'echo leaked'
echo "went on"
STEP
blind_step() { env PATH="$dir/deaf-bin:$dir/bin:$PATH" LIB="$here" OUT="$dir" REAL_STAT="$(command -v stat)" "$@" bash "$dir/blind.sh"; }
# no_guest <case>: the step in blind.log did not go on, and no word of the guest is in it.
no_guest() {
  if grep -E "went on|leaked|from the guest|add-mask" "$dir/blind.log" > /dev/null; then cat "$dir/blind.log" >&2; fail "$1: the script went on or the guest ran"; fi
}
for deaf in at-read-empty at-read-failing at-call; do
  rm -f "$dir/went-deaf"
  status=0
  blind_step DEAF="$deaf" > "$dir/blind.log" 2>&1 || status=$?
  [ "$status" != 0 ] || { cat "$dir/blind.log" >&2; fail "$deaf: the step ended well"; }
  grep -F "::error::guard: what" "$dir/blind.log" > /dev/null || { cat "$dir/blind.log" >&2; fail "$deaf: no error line says why"; }
  no_guest "$deaf"
done
ok "a stream whose identity cannot be read ends the script, at the reading and at a call"
rm -f "$dir/went-deaf"
status=0
blind_step > "$dir/blind.log" 2>&- || status=$?
[ "$status" != 0 ] || fail "an error stream closed at the reading: the step ended well"
if grep -F "the library is read" "$dir/blind.log" > /dev/null; then fail "an error stream closed at the reading: the library was read"; fi
no_guest "closed at the reading"
status=0
blind_step CLOSE=at-call > "$dir/blind.log" 2>&1 || status=$?
[ "$status" != 0 ] || fail "an error stream closed before a call: the step ended well"
no_guest "closed before a call"
ok "a closed stream ends the script, at the reading and at a call"
echo "guard_lib_test: all cases pass"
