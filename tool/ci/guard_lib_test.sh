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
echo "guard_lib_test: all cases pass"
