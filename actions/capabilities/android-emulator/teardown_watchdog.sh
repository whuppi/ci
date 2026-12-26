#!/usr/bin/env bash
# Runs the caller's command while the emulator is alive, with a watchdog that
# kills a stuck teardown, then reconciles the result from the test report.
#
#   teardown_watchdog.sh <command>
#
# On SwiftShader emulators (macOS Intel), Flutter's teardown hangs because the
# CPU-starved guest cannot be reached. Two sibling causes: adb stopApp() and
# uninstallApp() block on Binder IPC, and DDS shutdown() is fire-and-forget with
# no timeout. The watchdog kills both so flutter test exits cleanly. Harmless on
# hardware-accelerated runners.
#   adb side: https://github.com/flutter/flutter/issues/187785
#   dds side: https://github.com/flutter/flutter/issues/187984
#
# Called by emulator.sh. Env: INPUTS_REPORT_JSON (the repository's report path,
# workspace-relative), GITHUB_WORKSPACE (default: the current folder),
# INPUTS_RECONCILE (default true).
# Exits with the reconciler's status; the command's own exit code is ignored.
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
# NOT -e: the result reconciler at the end must run even when the command exits
# non-zero.
: "${ANDROID_EMULATOR_WATCHDOG_PAUSE:=30}"   # seconds between two looks for a stuck teardown
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
TMP="${ANDROID_EMULATOR_TMP:-/tmp}"
RECONCILE="${ANDROID_EMULATOR_RECONCILE:-$(ci_root)/tool/ci/reconcile_test_json.sh}"
RECONCILE_ON="${INPUTS_RECONCILE:-true}"
if [ "$RECONCILE_ON" = true ]; then REPORT_JSON="${INPUTS_REPORT_JSON:?INPUTS_REPORT_JSON is not set}"; fi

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

# Teardown watchdog. On CPU-starved CI emulators (macOS-Intel
# SwiftShader) flutter test's teardown hangs and never exits:
#   - adb force-stop / uninstall block on Binder IPC
#     (flutter#187785; #187876 added adb timeouts on master, not
#     yet on stable), and
#   - DDS shutdown is fire-and-forget with no timeout so the dart
#     development-service lingers (flutter#187984, the issue we
#     filed for this exact hang).
# Kill the stuck teardown
# processes so the run can finish; the result reconciler below
# decides pass/fail from the actual test output, not the exit
# code the kill leaves behind.
# pgrep -f "a|b" doesn't work on macOS — search separately.
# adb force-stop / uninstall: kill on sight — these processes only
# ever exist during teardown, so matching one always means a hang.
kill_match() {
  for pid in $(pgrep -f "$1" 2>/dev/null); do
    local cmd; cmd=$(ps -p "$pid" -o args= 2>/dev/null || true)
    grep -q "$2" <<< "$cmd" || continue
    echo "=== WATCHDOG: killing stuck $1 (PID $pid) to unblock teardown ==="
    kill -9 "$pid" 2>/dev/null || true
  done
}
# DDS runs for the WHOLE test session, so it must NOT be killed by
# name alone — that crashes the live DDS mid-run
# (VmServiceDisappearedException). Kill it ONLY in the exact
# frozen-teardown signature: a dartvm whose SOLE child is the DDS
# process AND it's idle at ~0% CPU. During the run dartvm has
# other children (app, adb) and DDS is busy, so this can't fire
# mid-test — it's self-gating, no text marker needed.
#
# Killing DDS can sever the harness tally after tests ran but before
# they were counted, so the "N passed" summary and the exit code both
# undercount (fire-and-forget DDS shutdown, flutter#187984).
#
# DDS is not always dartvm's child: from Dart 3.13.4 on macOS x64 the
# `dart` launcher starts DDS in a second process and exits, leaving a
# zombie under dartvm and DDS under PID 1. So the signature is: dartvm
# has no live child (zombies do not count), and a DDS that is its child
# or an orphan is idle. It must hold on two ticks in a row with no
# new output in the log between them: an orphaned DDS lives for the
# whole run, and dartvm is childless for stretches mid-test too.
DDS_IDLE_PREV=""
DDS_LOG_PREV=""
kill_stuck_dds() {
  local dvmpid kid stat live cand pid cpu idle="" size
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
      idle="$idle $pid"
      case " $DDS_IDLE_PREV " in *" $pid "*) ;; *) continue ;; esac
      echo "=== WATCHDOG: stuck DDS at teardown (PID $pid, cpu=${cpu}%)."
      echo "    dartvm has no live child and DDS is idle = dispose() hung on DDS. Killing. ==="
      kill -9 "$pid" 2>/dev/null || true
    done
  done
  DDS_IDLE_PREV="$idle"
}
# The watchdog's "WATCHDOG:" kill lines go to the same log (EOF-atomic, no
# clobber), where follow_file prints them, and the reconciler reads them from
# $OUT to tell a watchdog-severed suite teardown from a real one.
set -m
(
  while kill -0 $CMD_PID 2>/dev/null; do
    sleep "$ANDROID_EMULATOR_WATCHDOG_PAUSE"
    kill_match force-stop adb
    kill_match uninstall adb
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

# The watchdog kill -9s a DDS that dispose() hung on at teardown, which
# dirties the exit code even on a clean pass AND marks those tests
# result:"error" — the teardown failed, not the test (flutter#187984/
# #187785). So neither the exit code nor the JSON result alone is
# trusted. The reconciler reads the JSON for structure but takes the
# captured console ($OUT) too: a test whose body printed its pass mark
# counts as passed even when its teardown was killed, and the suite
# (tearDownAll) step — which has no body to mark — is treated as severed
# by the watchdog (its "WATCHDOG:" line is in $OUT) rather than a real
# failure. A body that never passed still fails. Android is the only
# surface that needs this — the SwiftShader emulator (macOS-Intel) is
# where the teardown hangs; everything else trusts its plain exit code.
echo ""
if [ "$RECONCILE_ON" != true ]; then
  echo "command exit was $EXIT (reconcile is off: it is the result)"
  exit "$EXIT"  # passes: with reconcile off the command's own status is the result
fi
echo "raw command exit was $EXIT (ignored — reconciling from the JSON report)"
WS="${GITHUB_WORKSPACE:-.}"
bash "$RECONCILE" "$WS/$REPORT_JSON" "$OUT"
exit $?  # passes: the status of the reconciler, which judged the report
