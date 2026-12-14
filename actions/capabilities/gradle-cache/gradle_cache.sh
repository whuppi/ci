#!/usr/bin/env bash
# The gradle-cache capability's logic, in three steps of action.yml, each one a
# phase:
#
#   remember  writes the restore's exact-hit result (HIT, the restore step's
#             cache-hit output) to RUNNER_TEMP/gradle-cache.hit; false when
#             HIT is empty. The two phases are separate action invocations,
#             so the result crosses to the save phase through this file, never
#             GITHUB_ENV.
#   read      names the result of the file for the save phase: the line
#             exact=<true|false> (false when there is no file), appended to
#             the file RESULT_FILE names (action.yml names GITHUB_OUTPUT)
#   stop      stops the Gradle daemons before the cache is saved
#
# `gradlew --stop` only asks the daemons to exit. A daemon, or another
# Gradle JVM such as the Kotlin compile daemon, keeps pruning
# caches/<version>/transforms for a moment, and a tar that reads the
# tree meanwhile fails with "file changed as we read it". So the stop
# waits until none is left (60 s), then kills the PIDs it found.
#
# Overrides for the offline test (gradle_cache_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   GRADLE_CACHE_ANDROID_DIR     the folder of gradlew (default example/android)
#   GRADLE_CACHE_STOP_LIMIT      how long the stop waits for the daemons (block below, default 60)
#   GRADLE_CACHE_STOP_PAUSE      seconds between two looks at the daemons (block below, default 1)
#
# The platform comes from uname, and the process list from pgrep or from
# powershell.exe, which a test replaces by stubs on PATH.
#
# Usage: gradle_cache.sh remember | read | stop
: "${GRADLE_CACHE_STOP_LIMIT:=60}"   # seconds the stop waits for the daemons to exit
: "${GRADLE_CACHE_STOP_PAUSE:=1}"    # seconds between two looks at the daemons
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

phase="${1:?usage: gradle_cache.sh remember | read | stop}"

android_dir="${GRADLE_CACHE_ANDROID_DIR:-example/android}"

remember_hit() {
  printf '%s' "${HIT:-false}" > "$RUNNER_TEMP/gradle-cache.hit"
}

read_hit() {
  hit=false; [ -f "$RUNNER_TEMP/gradle-cache.hit" ] && hit="$(cat "$RUNNER_TEMP/gradle-cache.hit")"
  write_result exact "$hit"
}

stop_daemons() {
  (cd "$android_dir" && ./gradlew --stop 2>/dev/null) || true
  # PIDs of every Gradle daemon and Kotlin compile daemon still alive.
  # Windows has no pgrep: the command lines come from WMI, and the
  # query's own process is left out (its command line holds the pattern).
  gradle_pids() {
    case "$(uname -s)" in
      MINGW*|MSYS*|CYGWIN*)
        powershell.exe -NoProfile -Command "Get-CimInstance Win32_Process | Where-Object { \$_.CommandLine -match 'GradleDaemon|KotlinCompileDaemon' -and \$_.ProcessId -ne \$PID } | ForEach-Object { \$_.ProcessId }" | tr -d '\r' | tr '\n' ' ' ;;
      *) pgrep -f 'GradleDaemon|KotlinCompileDaemon' | tr '\n' ' ' ;;
    esac
  }
  # no_gradle_daemon: 0 when no daemon is left, 1 while one is.
  no_gradle_daemon() {
    local left
    left="$(gradle_pids || true)"
    [ -z "${left// /}" ]
  }
  WAIT_SUBJECT=gradle-cache wait_until "$GRADLE_CACHE_STOP_LIMIT" "$GRADLE_CACHE_STOP_PAUSE" no_gradle_daemon || true
  pids=$(gradle_pids || true)
  if [ -n "${pids// /}" ]; then
    echo "still running after $GRADLE_CACHE_STOP_LIMIT s, killing: $pids"
    for pid in $pids; do
      case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*) taskkill //F //PID "$pid" >/dev/null 2>&1 || true ;;
        *) kill -9 "$pid" 2>/dev/null || true ;;
      esac
    done
    sleep 2
  else
    echo "no Gradle or Kotlin daemon left"
  fi
}

case "$phase" in
  remember) remember_hit ;;
  read)     read_hit ;;
  stop)     stop_daemons ;;
  *)        echo "usage: gradle_cache.sh remember | read | stop" >&2; exit 2 ;;
esac
