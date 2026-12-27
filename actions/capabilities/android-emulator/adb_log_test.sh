#!/usr/bin/env bash
# Tests: adb_log.sh
# Proves adb_log.sh offline, on logs written here. Covers: the count of ended
# connections after the mark, with and without any; a missing log, whose count
# is unknown and never 0; a log that a new server began again; a server that was
# started again; the copy for the artifact; the path on each system.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/work" "$dir/bin"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

log="$dir/adb.log"
copy="$dir/work/test-results/android-adb-server.log"
ended() { echo "12-27 12:58:4$1.300  9568 31805 I adb     : transport.cpp:1171 emulator-5554: connection terminated: read failed"; }
noise="12-27 12:58:40.000  9568 31805 W adb     : sockets.cpp:310 timeout expired while flushing socket, closing"

# report <script>: runs it with adb_log.sh sourced, in a folder of a row.
report() {
  (cd "$dir/work" && env LIB="$here/adb_log.sh" LOG="$log" ANDROID_ADB_LOG_PATH="$log" ROW_SCREENS_ARTIFACT="${artifact:-}" \
    bash -euo pipefail -c 'source "$LIB"; '"$1") > "$dir/out" 2>&1 || fail "the report failed: $(cat "$dir/out")"
}
count="android-emulator: 'connection terminated' lines in the adb server's log after"

ended 1 > "$log"
echo "$noise" >> "$log"
export LATER
LATER="$(ended 2; echo "$noise"; ended 3)"
artifact="phone-screens-a row"
report 'adb_log_mark "the phone had settled"; printf "%s\n" "$LATER" >> "$LOG"; adb_log_report'
artifact=""
has "$dir/out" "$count the phone had settled: 2"
has "$dir/out" "12:58:42.300"
has "$dir/out" "12:58:43.300"
hasnt "$dir/out" "12:58:41.300"
hasnt "$dir/out" "flushing"
cmp -s "$log" "$copy" || fail "the whole log was not copied"
has "$dir/out" "kept in the artifact phone-screens-a row of this run"
ok "the connections that ended after the mark are counted and printed with their times, and the whole log is copied"

report 'adb_log_mark "the phone had settled"; adb_log_report'
has "$dir/out" "$count the phone had settled: 0"
hasnt "$dir/out" "::group::"
hasnt "$dir/out" "artifact"
ok "a log with no ended connection after the mark says 0"

report 'adb_log_mark "the phone had settled"; echo "--- adb starting (pid 7) ---" >> "$LOG"; adb_log_report'
has "$dir/out" "$count the phone had settled: 0"
has "$dir/out" "adb starting (pid 7)"
ok "a server that was started again is shown, since its end writes no line of its own"

report 'adb_log_mark "the phone had settled"; printf "%s\n" "$LATER" | sed -n 1p > "$LOG"; adb_log_report'
has "$dir/out" "$count the phone had settled: 1"
ok "a log that was begun again after the mark is counted from its start"

rm -f "$log"
report 'adb_log_mark "the phone had settled"; adb_log_report'
has "$dir/out" "the adb server's log is missing ($log), so it is unknown whether adb lost the phone"
hasnt "$dir/out" "$count"
[ ! -e "$copy" ] || fail "a missing log left the copy of an earlier one"
ok "a missing log is said to be missing, with its path, and gives no count"

# The path on each system: uname is a stub.
printf '#!/usr/bin/env bash\necho "$SYSTEM"\n' > "$dir/bin/uname"
chmod +x "$dir/bin/uname"
path() {
  env -u ANDROID_ADB_LOG_PATH -u TMPDIR -u TMP -u TEMP LIB="$here/adb_log.sh" PATH="$dir/bin:$PATH" "$@" bash -c 'source "$LIB"; adb_log_path'
}
want() { [ "$1" = "$2" ] || fail "the path is $1, not $2"; }
want "$(path SYSTEM=Linux)" "/tmp/adb.$(id -u).log"
want "$(path SYSTEM=Darwin TMPDIR=/var/x)" "/var/x/adb.$(id -u).log"
want "$(path SYSTEM=MINGW64_NT-10.0 TMP=/t)" "/t/adb.log"
want "$(path SYSTEM=Linux TMPDIR=/var/x ANDROID_ADB_LOG_PATH=/own/log)" "/own/log"
ok "the path is adb's own: its variable, then TMPDIR or /tmp with the user's id, and the temporary folder on Windows"

echo "adb_log_test: all cases pass"
