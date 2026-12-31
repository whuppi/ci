#!/usr/bin/env bash
# Runs the caller's command while the emulator is alive, ends a teardown that hangs,
# and judges the run by its exit code and its test reports, both.
#
#   teardown_watchdog.sh <command>
#
# On an emulator with a software GPU (macOS Intel) the teardown of `flutter test` can
# hang after the last test: `adb shell am force-stop` and `adb uninstall` wait for a
# starved guest, and the Dart development service (DDS) is told to end and nobody
# looks whether it does. Flutter ends all three by itself from 3.47 on (30 seconds for each
# adb call, 5 for DDS); this script does it for a row with an older one.
#   adb side: https://github.com/flutter/flutter/issues/187785
#   dds side: https://github.com/flutter/flutter/issues/187984
#
# Nothing is ended while a test may still run:
#   DDS   carries the tests' own connection, so ending it early cuts every test that is
#         left. It is ended only when the report of its run holds the `done` event, which
#         the test program writes once the last test and the phone's app are over. A silent
#         log, an idle DDS and a childless dartvm are all true in the middle of a
#         long test too; they are asked for as well, and prove nothing alone.
#   adb   a force-stop or an uninstall also comes before a test file, when its app is
#         installed anew, and takes a second or two. One is ended only when the same process
#         is there at two looks in a row, the 30 seconds Flutter itself gives it. The
#         report cannot say more: it has no `done` yet at this point of a teardown.
# With INPUTS_RECONCILE=false there is no report, so DDS is never ended: a row on a
# Flutter before 3.47 whose DDS hangs then ends at the row's own limit, by name.
#
# The verdict: the command's exit code must be 0 AND each report green
# (tool/ci/reconcile_test_json.sh). A teardown that is ended after the tests changes neither:
# the test program has set its exit code before, and Flutter goes on after an adb
# call that was ended. A report from before the command is deleted first, so an old one
# never speaks for this run.
#
# Called by emulator.sh. Env: INPUTS_REPORT_JSON (the reports the command writes, separated
# by spaces, workspace-relative: a command that runs `flutter test` twice names both),
# GITHUB_WORKSPACE (default: the current folder), INPUTS_RECONCILE (default true).
# With INPUTS_RECONCILE=false, for a command that is not a test run, no report
# is needed or read and the exit status is the command's own.
#
# Overrides for the offline test (teardown_watchdog_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   ANDROID_EMULATOR_TMP             folder of the command's log (default /tmp)
#   ANDROID_EMULATOR_WATCHDOG_PAUSE  seconds between two looks for a stuck teardown
#                            (block below, default 30)
#   ANDROID_EMULATOR_RECONCILE       the reconciler (default tool/ci/reconcile_test_json.sh
#                            of this checkout, three levels up from this file)
#
# NOT -e: the reports are judged also when the command exits non-zero.
: "${ANDROID_EMULATOR_WATCHDOG_PAUSE:=30}"   # seconds between two looks for a stuck teardown
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
TMP="${ANDROID_EMULATOR_TMP:-/tmp}"
RECONCILE="${ANDROID_EMULATOR_RECONCILE:-$(ci_root)/tool/ci/reconcile_test_json.sh}"
RECONCILE_ON="${INPUTS_RECONCILE:-true}"
reports=()
if [ "$RECONCILE_ON" = true ]; then
  while IFS= read -r report; do
    [ -z "$report" ] || reports+=("${GITHUB_WORKSPACE:-.}/$report")
  done <<< "$(list_words "${INPUTS_REPORT_JSON:-}")"
  if [ "${#reports[@]}" = 0 ]; then
    echo "::error::android-emulator: INPUTS_REPORT_JSON is not set, so no report can judge the command" >&2
    exit 1
  fi
  rm -f "${reports[@]}"
fi

OUT="$TMP/emulator-cmd.log"
: > "$OUT"

# The command appends to the log file (plain redirect, so $? is its own exit
# code), and follow_file prints the file to the console while the run goes on.
# Append mode lets the watchdog below share this log without clobbering: both
# writers seek to EOF atomically, and the command writes a final tally AFTER
# the watchdog's kill line. Job control gives the command its own process group.
set -m
bash -c "$1" >> "$OUT" 2>&1 &
CMD_PID=$!
set +m

# kill_stuck_adb <command>: ends an adb call of that name that was there at the look
# before too. ADB_PREV holds the calls of the last look, ADB_NOW those of this one.
ADB_PREV=""
ADB_NOW=""
kill_stuck_adb() {
  local pid cmd
  # pgrep -f "a|b" does not work on macOS, so each name is asked for alone.
  for pid in $(pgrep -f "$1" 2>/dev/null); do
    cmd=$(ps -p "$pid" -o args= 2>/dev/null || true)
    grep -q adb <<< "$cmd" || continue
    ADB_NOW="$ADB_NOW $pid"
    case " $ADB_PREV " in *" $pid "*) ;; *) continue ;; esac
    echo "=== WATCHDOG: adb $1 (PID $pid) was there at two looks, $ANDROID_EMULATOR_WATCHDOG_PAUSE s apart: ending it to unblock the teardown ==="
    kill -9 "$pid" 2>/dev/null || true
  done
}

# finished_reports: how many seconds ago the last of the reports was finished. Fails when
# there is none, or when one is being written, which is a run that goes on. `done` is the
# last line a run writes, and no test's own output can look like it: a quote inside a
# value is escaped.
finished_reports() {
  local report found=""
  for report in ${reports[@]+"${reports[@]}"}; do
    [ -s "$report" ] || continue  # passes: a report that is not there yet; with none at all the function fails
    tail -n 1 "$report" | grep -E '"type":[[:space:]]*"done"' > /dev/null || return 1
    found="$found$report"$'\n'
  done
  [ -n "$found" ] || return 1
  printf '%s' "$found" | perl -lne '$t = (stat)[9]; $last = $t if $t > $last; END { print time - $last }'
}

# running_for <pid>: the seconds since the process began (ps writes [[days-]hours:]min:sec).
running_for() {
  ps -p "$1" -o etime= 2>/dev/null |
    awk '{ days = 0; if (split($1, d, "-") == 2) { days = d[1]; $1 = d[2] } n = split($1, p, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + p[i]; print days * 86400 + s }'
}

# DDS is not always dartvm's child: from Dart 3.13.4 on macOS x64 the
# `dart` launcher starts DDS in a second process and exits, leaving a
# zombie under dartvm and DDS under PID 1. So the one that is looked for is the child
# or an orphan, idle, under a dartvm with no live child (zombies do not count), at two
# looks in a row with no new output in the log between them. And it began before the last
# report was finished: a younger one belongs to a run that names no report.
DDS_IDLE_PREV=""
DDS_LOG_PREV=""
kill_stuck_dds() {
  local dvmpid kid stat live cand pid cpu idle="" size ended age
  if ! ended="$(finished_reports)"; then
    DDS_IDLE_PREV=""
    return 0  # passes: no report says that its tests are over, so a run may go on
  fi
  size=$(wc -c < "$OUT" | tr -d ' ')
  if [ "$size" != "$DDS_LOG_PREV" ]; then
    DDS_LOG_PREV="$size"
    DDS_IDLE_PREV=""
    return 0  # passes: the log still grows, so nothing is idle yet
  fi
  for dvmpid in $(pgrep -f dartvm 2>/dev/null); do
    live=0; cand=""
    for kid in $(pgrep -P "$dvmpid" 2>/dev/null); do
      stat=$(ps -p "$kid" -o stat= 2>/dev/null)
      case "$stat" in Z*|"") continue ;; esac
      if ps -p "$kid" -o args= 2>/dev/null | grep development-service >/dev/null; then
        cand="$cand $kid"
      else
        live=1
      fi
    done
    [ "$live" = 0 ] || continue
    for pid in $(pgrep -f development-service 2>/dev/null); do
      [ "$(ps -p "$pid" -o ppid= 2>/dev/null | tr -d ' ')" = 1 ] && cand="$cand $pid"
    done
    for pid in $cand; do
      cpu=$(ps -p "$pid" -o %cpu= 2>/dev/null | tr -d ' ')
      echo "${cpu:-1}" | awk '{ exit ($1 > 0.5) }' || continue
      age="$(running_for "$pid")"
      [ "${age:-0}" -gt "$ended" ] || continue
      idle="$idle $pid"
      case " $DDS_IDLE_PREV " in *" $pid "*) ;; *) continue ;; esac
      echo "=== WATCHDOG: stuck DDS at teardown (PID $pid, cpu=${cpu}%)."
      echo "    Its report was finished $ended s ago, dartvm has no live child and DDS is idle. Ending it. ==="
      kill -9 "$pid" 2>/dev/null || true
    done
  done
  DDS_IDLE_PREV="$idle"
}
# The WATCHDOG lines go to the same log (EOF-atomic, no clobber), where follow_file
# prints them.
set -m
(
  while kill -0 $CMD_PID 2>/dev/null; do
    sleep "$ANDROID_EMULATOR_WATCHDOG_PAUSE"
    ADB_NOW=""
    kill_stuck_adb force-stop
    kill_stuck_adb uninstall
    ADB_PREV="$ADB_NOW"
    kill_stuck_dds
  done
) >> "$OUT" 2>&1 &
WATCHDOG_PID=$!
set +m
# The watchdog is the last writer of the log: it stops only when it is killed
# below, after the command has ended, so the follower follows it.
follow_file "$OUT" "$WATCHDOG_PID" &
FOLLOW_PID=$!

wait $CMD_PID 2>/dev/null
EXIT=$?

# The watchdog's group (its subshell and the sleep it runs) ends with the kill.
# follow_file returns once the watchdog has ended, after the last line either wrote.
kill -- -"$WATCHDOG_PID" 2>/dev/null || true
wait $WATCHDOG_PID 2>/dev/null || true
wait $FOLLOW_PID 2>/dev/null || true

echo ""
if [ "$RECONCILE_ON" != true ]; then
  echo "command exit was $EXIT (reconcile is off: it is the result)"
  exit "$EXIT"  # passes: with reconcile off the command's own status is the result
fi
echo "the command's exit was $EXIT; its reports are judged next, and both must be good"
verdict=0
bash "$RECONCILE" "${reports[@]}" || verdict=$?
if [ "$verdict" = 0 ] && [ "$EXIT" != 0 ]; then
  echo "❌ the reports are green, and the command itself ended with $EXIT: something in it failed that no report holds"
  verdict="$EXIT"
fi
exit "$verdict"  # passes: the reports and the command's exit code, judged together
