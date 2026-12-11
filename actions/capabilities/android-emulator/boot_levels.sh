#!/usr/bin/env bash
# Boots each Android level of the classes a run names, one after the other on one machine, and fails at the end when a level did not boot.
#
#   boot_levels.sh
#
# For each line of levels.txt whose class is among the run's classes, in the
# table's order, inside a log group: installs the level's system image, creates
# the AVD and boots the phone cold through the capability's own scripts, in the
# order the action's Linux steps call them (adb_start.sh, emulator_version.sh,
# emulator.sh run), reads ro.build.version.sdk from the device and fails the level
# unless it is the level's whole number (37.0 gives 37). Then it stops the
# emulator, removes the AVD (the scripts keep an existing one named test) and the
# level's system image so the disk does not fill, and prints the free disk.
# A level that fails or runs out of time is recorded and the next one is taken.
# At the end one table (level, tag, result, seconds) goes to standard output and,
# when GITHUB_STEP_SUMMARY is set, to that file as markdown. Exits 1 when a level
# failed or no level matched the classes.
#
# Env: ANDROID_HOME, INPUTS_CLASSES (words, as the classes output of
# actions/matrix-filter gives them: base, pair-wise). The limits of one boot,
# ANDROID_EMULATOR_BOOT_SECONDS and ANDROID_EMULATOR_SETTLE_SECONDS, are read by
# emulator.sh.
#
# Overrides for the offline test (boot_levels_test.sh); each default is what a
# runner uses, so nothing changes when they are unset:
#   ANDROID_EMULATOR_LEVELS              the table (default levels.txt beside this file)
#   ANDROID_EMULATOR_LEVEL_SECONDS       the longest one level may take (default 360)
#   ANDROID_EMULATOR_ADB_START_SCRIPT    default adb_start.sh beside this file
#   ANDROID_EMULATOR_VERSION_SCRIPT      default emulator_version.sh beside this file
#   ANDROID_EMULATOR_RUN_SCRIPT          default emulator.sh beside this file
#   ANDROID_EMULATOR_TMP                 folder of emulator.sh's pid file (default /tmp)
set -uo pipefail

SDK="${ANDROID_HOME:?ANDROID_HOME is not set}"
CLASSES="${INPUTS_CLASSES:?INPUTS_CLASSES is not set}"
here="$(cd "$(dirname "$0")" && pwd)"
TABLE="${ANDROID_EMULATOR_LEVELS:-$here/levels.txt}"
LIMIT="${ANDROID_EMULATOR_LEVEL_SECONDS:-360}"
ADB_START="${ANDROID_EMULATOR_ADB_START_SCRIPT:-$here/adb_start.sh}"
VERSION="${ANDROID_EMULATOR_VERSION_SCRIPT:-$here/emulator_version.sh}"
RUN="${ANDROID_EMULATOR_RUN_SCRIPT:-$here/emulator.sh}"
TMP="${ANDROID_EMULATOR_TMP:-/tmp}"
# The folder emulator.sh creates the AVD in.
AVD_HOME="$HOME/.android/avd"

# Ends a process and everything it started.
kill_tree() {
  local kid
  for kid in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$kid"; done
  kill -9 "$1" 2>/dev/null || true
}

# The steps of one level, in a subshell of its own.
boot_level() {
  local level="$1" want="${1%%.*}" check
  unset RESULT_FILE
  export INPUTS_API_LEVEL="$level" SNAP_FLAG=-no-snapshot INPUTS_RECONCILE=false
  check='level="$("$ANDROID_HOME/platform-tools/adb" shell getprop ro.build.version.sdk | tr -d "\r")"; echo "sdk level $level"; test "$level" = '"$want"
  bash "$ADB_START" && bash "$VERSION" && bash "$RUN" run "$check"
}

# Runs boot_level and ends it after LIMIT seconds, returning 124 then.
boot_bounded() {
  local pid end
  (boot_level "$1") </dev/null &
  pid=$!
  end=$((SECONDS + LIMIT))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$end" ]; then
      kill_tree "$pid"
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.2
  done
  wait "$pid"
}

# The emulator is down, the AVD and the level's image are gone.
clean_up() {
  local level="$1" tag="$2" pid
  pid=$(cat "$TMP/emulator.pid" 2>/dev/null || true)
  if [ -n "$pid" ]; then kill_tree "$pid"; fi
  rm -f "$TMP/emulator.pid"
  if [ -x "$SDK/platform-tools/adb" ]; then "$SDK/platform-tools/adb" kill-server >/dev/null 2>&1 || true; fi
  rm -rf "${AVD_HOME:?}/test.avd" "${AVD_HOME:?}/test.ini"
  rm -rf "${SDK:?}/system-images/android-${level:?}/${tag:?}"
  rmdir "$SDK/system-images/android-$level" 2>/dev/null || true
  df -h / 2>&1 || true
}

# A phone left by an earlier step of the job (the action itself, at its
# default level) would be taken for the first level's: emulator.sh keeps an
# AVD named test when it finds one.
rm -rf "${AVD_HOME:?}/test.avd" "${AVD_HOME:?}/test.ini"

rows=""
failed=0
taken=0
exec 3< "$TABLE"
while IFS=$'\t' read -r level tag class <&3; do
  case "$level" in '' | '#'*) continue ;; esac
  case " $CLASSES " in *" $class "*) ;; *) continue ;; esac
  taken=$((taken + 1))
  echo "::group::API level $level ($tag)"
  start=$SECONDS
  status=0
  boot_bounded "$level" || status=$?
  clean_up "$level" "$tag"
  seconds=$((SECONDS - start))
  case "$status" in
    0) result=pass ;;
    124) result=timeout ;;
    *) result=fail ;;
  esac
  echo "::endgroup::"
  if [ "$result" != pass ]; then
    failed=$((failed + 1))
    echo "::error::android-emulator: API level $level: $result after ${seconds}s" >&2
  fi
  rows="$rows$level	$tag	$result	$seconds
"
done
exec 3<&-

if [ "$taken" = 0 ]; then
  echo "::error::android-emulator: no level of $TABLE has a class among: $CLASSES" >&2
  exit 1
fi

{
  printf '%-7s %-10s %-8s %s\n' level tag result seconds
  while IFS=$'\t' read -r level tag result seconds; do
    [ -n "$level" ] || continue
    printf '%-7s %-10s %-8s %s\n' "$level" "$tag" "$result" "$seconds"
  done <<EOF
$rows
EOF
}
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "| level | tag | result | seconds |"
    echo "| --- | --- | --- | --- |"
    while IFS=$'\t' read -r level tag result seconds; do
      [ -n "$level" ] || continue
      echo "| $level | $tag | $result | $seconds |"
    done <<EOF
$rows
EOF
  } >> "$GITHUB_STEP_SUMMARY"
fi

[ "$failed" = 0 ]
