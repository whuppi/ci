#!/usr/bin/env bash
# Ends an iOS simulator launch that lost Flutter's VM-service line, and starts it again.
#
# On a simulator, `flutter test integration_test` launches the app and learns
# the VM service's address only from one line of the simulator's live log. The
# tool starts that log stream at the same moment as the app, reads no past log
# and waits with no time limit (flutter_tools, lib/src/ios/simulators.dart).
# When the app prints the line before the stream has attached, the tool stays
# at "Waiting for VM Service port to be available..." until the job's limit,
# though the app is running. This script runs the command, and when that line
# is the last output for IOS_SIMULATOR_LAUNCH_LIMIT seconds, it ends the command and the
# app and starts the command again. A command that ends by itself, with any
# exit code, is never started again.
#
# The race is https://github.com/flutter/flutter/issues/181771, fixed in the
# tool by https://github.com/flutter/flutter/pull/193142, which is in Flutter
# 3.51 and not in 3.50. This watchdog does by restarting what that fix does by
# waiting for the log stream before the launch; it goes when no repository pins a
# Flutter older than the fix.
#
# Run by row as a prefix on a row that boots a simulator (the
# capability's output names this file); launch_watchdog_test.sh proves it
# offline. The line it watches is a trace line, so the target must run Flutter
# with -v on CI.
#
# Settings, read from the environment:
#   IOS_SIMULATOR_LAUNCH_LIMIT  seconds the launch line may stay the last line (default 120)
#   IOS_SIMULATOR_LAUNCH_PAUSE  seconds between looks at the output (default 5; the test sets 0.1)
#   IOS_LAUNCH_RESTARTS         how many times the command is started again (default 2)
#
# Usage: launch_watchdog.sh <command> [args...]
: "${IOS_SIMULATOR_LAUNCH_LIMIT:=120}"          # seconds the launch line may stay the last line
: "${IOS_SIMULATOR_LAUNCH_PAUSE:=5}"            # seconds between looks at the output
: "${IOS_SIMULATOR_LAUNCH_STOP_LIMIT:=10}"      # seconds a launch gets after TERM before KILL
: "${IOS_SIMULATOR_LAUNCH_STOP_PAUSE:=0.1}"     # seconds between looks for the launch to end
set -uo pipefail

[ $# -gt 0 ] || { echo "usage: $0 <command> [args...]" >&2; exit 2; }

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/ios_simulator_limits.sh"
MARK='Waiting for VM Service port to be available'
restarts="${IOS_LAUNCH_RESTARTS:-2}"
total=$((restarts + 1))

log=""
trap '[ -z "$log" ] || rm -f "$log"' EXIT

# Ends the app of the last "simctl launch" line in the log, so the next start
# launches it fresh.
end_app() {
  local ids udid bundle
  ids="$(awk '/simctl launch / { l = $0 }
    END { n = split(l, w, " "); for (i = 1; i < n; i++) if (w[i] == "launch") { print w[i + 1], w[i + 2]; break } }' "$log")"
  read -r udid bundle <<< "$ids"
  if [ -n "${udid:-}" ] && [ -n "${bundle:-}" ]; then
    bounded "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl terminate "$udid" "$bundle" || true
  else
    echo "launch_watchdog: no simctl launch line found, the app is left as it is"
  fi
}

# Ends the process group of $1: TERM, up to IOS_SIMULATOR_LAUNCH_STOP_LIMIT
# seconds of grace, then KILL.
end_group() {
  local pid="$1" deadline
  kill -TERM -- "-$pid" 2>/dev/null || true
  deadline="$(clock_at "$IOS_SIMULATOR_LAUNCH_STOP_LIMIT")"
  while kill -0 "$pid" 2>/dev/null && ! clock_past "$(clock_at)" "$deadline"; do
    sleep "$(clock_nap "$IOS_SIMULATOR_LAUNCH_STOP_PAUSE" "$deadline")"
  done
  kill -KILL -- "-$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}

attempt=1
while [ "$attempt" -le "$total" ]; do
  log="$(mktemp)"
  # The command writes to the log file, and follow_file copies what it writes to
  # the console. Job control gives the command its own process group, so a kill
  # of the group reaches what it started.
  set -m
  "$@" >> "$log" 2>&1 &
  pid=$!
  set +m
  follow_file "$log" "$pid" &
  follow_pid=$!

  still=0
  seen=-1
  hung=0
  while kill -0 "$pid" 2>/dev/null; do
    sleep "$IOS_SIMULATOR_LAUNCH_PAUSE"
    lines="$(wc -l < "$log")"
    lines=$((lines + 0))
    last="$(awk 'NF { last = $0 } END { print last }' "$log")"
    if [ "$lines" -eq "$seen" ] && [ "${last#*"$MARK"}" != "$last" ]; then
      still="$(awk -v a="$still" -v b="$IOS_SIMULATOR_LAUNCH_PAUSE" 'BEGIN { print a + b }')"
    else
      still=0
    fi
    seen="$lines"
    if awk -v a="$still" -v b="$IOS_SIMULATOR_LAUNCH_LIMIT" 'BEGIN { exit !(a >= b) }'; then
      hung=1
      break
    fi
  done

  if [ "$hung" -eq 0 ]; then
    code=0
    wait "$pid" || code=$?
    # follow_file returns once the command has ended, after its last line
    wait "$follow_pid"
    exit "$code"  # passes: the status of the command it watched
  fi

  echo "::warning::iOS launch lost the VM service line: no output for ${still}s after \"$MARK\"; ending this launch (start $attempt of $total)"
  end_group "$pid"
  wait "$follow_pid" 2>/dev/null || true
  end_app
  rm -f "$log"
  log=""
  attempt=$((attempt + 1))
done

echo "::error::ios-simulator: iOS launch lost the VM service line in every one of $total starts" >&2
exit 1
