#!/usr/bin/env bash
# Proves gradle_cache.sh offline. Nothing is stopped or killed: stubs on PATH
# stand in for uname, pgrep, powershell.exe, kill, taskkill and sleep, and a
# stub gradlew sits in a folder the GRADLE_CACHE_ANDROID_DIR override names. Covers:
#   remember  the hit file holds the restore's cache-hit text, false when empty
#   read      exact=<hit> appended to the result file, false when no file
#   stop      gradlew --stop first; a daemon that exits in time ends the wait
#             early; one that stays is killed (kill, or taskkill on Windows)
#             after the wait, then 2 seconds of sleep; none left is reported
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/android" "$dir/runner-temp"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

# --- the stubs -----------------------------------------------------------

cat > "$dir/android/gradlew" <<'STUB'
#!/usr/bin/env bash
echo "gradlew $*" >> "$ORDER_LOG"
STUB
printf '#!/usr/bin/env bash\necho "${UNAME_S:-Linux}"\n' > "$dir/bin/uname"
# pgrep and powershell.exe answer with the PIDs in PIDS while fewer than
# BUSY_CALLS calls were made, or always when BUSY_CALLS is forever; then nothing
# (pgrep exits 1 on no match, as the real one does). A count is for a case that
# ends by daemons leaving: the stubbed sleep returns at once, so a limit case
# needs forever, which keeps the wait busy until its own limit. powershell.exe
# ends its lines with CRLF.
cat > "$dir/bin/pgrep" <<'STUB'
#!/usr/bin/env bash
echo "pgrep $*" >> "$ORDER_LOG"
n=$(wc -l < "$ORDER_LOG.polls" | tr -d ' ')
echo poll >> "$ORDER_LOG.polls"
if [ "${BUSY_CALLS:-0}" = forever ] || [ "$n" -lt "${BUSY_CALLS:-0}" ]; then printf '%s\n' $PIDS; exit 0; fi
exit 1
STUB
cat > "$dir/bin/powershell.exe" <<'STUB'
#!/usr/bin/env bash
echo "powershell.exe $1" >> "$ORDER_LOG"
n=$(wc -l < "$ORDER_LOG.polls" | tr -d ' ')
echo poll >> "$ORDER_LOG.polls"
if [ "${BUSY_CALLS:-0}" = forever ] || [ "$n" -lt "${BUSY_CALLS:-0}" ]; then for p in $PIDS; do printf '%s\r\n' "$p"; done; fi
exit 0
STUB
for name in taskkill sleep; do
  printf '#!/usr/bin/env bash\necho "%s $*" >> "$ORDER_LOG"\n' "$name" > "$dir/bin/$name"
done
# kill is a builtin, which a stub on PATH never replaces; an exported function
# does, in the bash that gradle_cache.sh runs. Nothing real is ever killed.
kill() { echo "kill $*" >> "$ORDER_LOG"; }
export -f kill
chmod +x "$dir/android/gradlew" "$dir/bin/"*

# --- running the script --------------------------------------------------

# run <expected exit> <phase> [VAR=value...]: output in $dir/out, the order log
# in $dir/order.
run() {
  local want="$1" phase="$2" got=0
  shift 2
  : > "$dir/order"; : > "$dir/order.polls"; : > "$dir/out"
  env ORDER_LOG="$dir/order" RUNNER_TEMP="$dir/runner-temp" GRADLE_CACHE_ANDROID_DIR="$dir/android" \
    PATH="$dir/bin:$PATH" "$@" bash "$here/gradle_cache.sh" "$phase" > "$dir/out" 2>&1 || got=$?
  if [ "$got" != "$want" ]; then cat "$dir/out" >&2; fail "$phase: exit $got, expected $want"; fi
}
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }
count() { grep -c -- "$2" "$1" || true; }

# --- remember and read ---------------------------------------------------

hit="$dir/runner-temp/gradle-cache.hit"
run 0 read RESULT_FILE="$dir/result"
[ "$(cat "$dir/result")" = "exact=false" ] || fail "read: no hit file did not give exact=false"
ok "read: with no hit file the line is exact=false"
run 0 remember HIT=true
[ "$(cat "$hit")" = "true" ] || fail "remember: the file holds $(cat "$hit")"
run 0 remember HIT=
[ "$(cat "$hit")" = "false" ] || fail "remember: an empty HIT gave $(cat "$hit")"
run 0 remember HIT=false
[ "$(cat "$hit")" = "false" ] || fail "remember: false gave $(cat "$hit")"
ok "remember: the file holds the hit text, false when it is empty, and no newline"
run 0 remember HIT=true
rm -f "$dir/result"
run 0 read RESULT_FILE="$dir/result"
[ "$(cat "$dir/result")" = "exact=true" ] || fail "read: expected exact=true"
printf 'earlier=1\n' > "$dir/result"
run 0 read RESULT_FILE="$dir/result"
[ "$(cat "$dir/result")" = "$(printf 'earlier=1\nexact=true')" ] || fail "read: the lines already in the result file were overwritten"
ok "read: exact=true after a hit, appended to the lines already in the file"
rm -f "$hit"

# --- stop ----------------------------------------------------------------

run 0 stop
has "$dir/order" "gradlew --stop"
has "$dir/out" "no Gradle or Kotlin daemon left"
hasnt "$dir/order" "kill"
hasnt "$dir/order" "sleep"
ok "stop: gradlew --stop first, and nothing to wait for or kill when no daemon is left"

run 0 stop PIDS="9000111 9000222" BUSY_CALLS=3
has "$dir/out" "no Gradle or Kotlin daemon left"
hasnt "$dir/out" "still running"
hasnt "$dir/order" "kill"
ok "stop: daemons that exit before the limit end the wait, and none is killed"

started=$SECONDS
run 0 stop PIDS="9000111 9000222" BUSY_CALLS=forever GRADLE_CACHE_STOP_LIMIT=4
[ $((SECONDS - started)) -ge 3 ] || fail "stop: the wait ended after $((SECONDS - started)) s, before its 4 s limit"
has "$dir/out" "gradle-cache: 'no_gradle_daemon' did not succeed in 4 seconds"
has "$dir/out" "still running after 4 s, killing: 9000111 9000222 "
has "$dir/order" "kill -9 9000111"
has "$dir/order" "kill -9 9000222"
[ "$(count "$dir/order" '^sleep 2$')" = 1 ] || fail "stop: expected 2 seconds of sleep after the kills"
hasnt "$dir/order" "taskkill"
ok "stop: daemons still there at the limit are named, killed with kill -9, then two seconds pass"

run 0 stop UNAME_S=MINGW64_NT-10.0 PIDS="9000333 9000444" BUSY_CALLS=forever GRADLE_CACHE_STOP_LIMIT=2
has "$dir/order" "powershell.exe -NoProfile"
hasnt "$dir/order" "pgrep"
has "$dir/out" "still running after 2 s, killing: 9000333 9000444 "
has "$dir/order" "taskkill //F //PID 9000333"
has "$dir/order" "taskkill //F //PID 9000444"
hasnt "$dir/order" "kill -9"
ok "stop on Windows: the PIDs come from powershell.exe with the carriage returns cut, and taskkill ends them"

run 0 stop UNAME_S=MINGW64_NT-10.0 PIDS="9000333" BUSY_CALLS=1
has "$dir/out" "no Gradle or Kotlin daemon left"
ok "stop on Windows: a daemon that exits ends the wait"

# A gradlew that fails, or is missing, never stops the script.
printf '#!/usr/bin/env bash\nexit 1\n' > "$dir/android/gradlew"
run 0 stop
rm "$dir/android/gradlew"
run 0 stop
has "$dir/out" "no Gradle or Kotlin daemon left"
ok "stop: a failing or a missing gradlew does not stop the script"

run 2 bogus
ok "a phase that does not exist exits 2"
echo "gradle_cache_test: all cases pass"
