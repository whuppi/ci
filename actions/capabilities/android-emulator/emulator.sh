#!/usr/bin/env bash
# The Android emulator on Linux and macOS: boot, wait until the framework has
# settled, then either save a snapshot or run a command.
#
#   emulator.sh snapshot          cold boot, settle, kill: the kill saves the
#                                 quick-boot snapshot the cache archives
#   emulator.sh run <command>     boot (from the snapshot when there is one),
#                                 settle, unlock, animations off, prove that the
#                                 row's browser loads a page when it asks for one
#                                 (browser_page.sh), run <command> through
#                                 teardown_watchdog.sh while browser_page.sh
#                                 saves that browser's screens, kill. The
#                                 screens stay only when <command> failed. A
#                                 run that fails at any step after the launch
#                                 reports the adb server's log (adb_log.sh).
#
# Env: ANDROID_HOME, INPUTS_API_LEVEL (the AVD's API level), INPUTS_IMAGE (the
# system image's tag; empty is image_tag.sh's rule), SNAP_FLAG for `run`
# (-no-snapshot-save to resume and discard, -no-snapshot for a cold boot),
# INPUTS_REPORT_JSON for `run` (read by the watchdog), INPUTS_FIREFOX_ANDROID
# for `run` (true installs the pinned Firefox, install_firefox_android.sh,
# before the command).
#
# Overrides for the offline test (emulator_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   ANDROID_EMULATOR_TMP              folder of the pid file and the emulator's log
#                             (default /tmp)
#   ANDROID_EMULATOR_WATCHDOG         the script that runs the command (default
#                             teardown_watchdog.sh beside this file)
#   ANDROID_EMULATOR_INSTALL_FIREFOX  the script that installs Firefox (default
#                             install_firefox_android.sh beside this file)
#   ANDROID_EMULATOR_BROWSER_PAGE     the script that proves the browser of the row
#                             (default browser_page.sh beside this file)
: "${ANDROID_EMULATOR_STOP_LIMIT:=60}"          # the emulator process ends after its kill, or it is killed
: "${ANDROID_EMULATOR_STOP_PAUSE:=0.1}"         # seconds between looks at the stopping emulator
: "${ANDROID_EMULATOR_WATCH_STOP_LIMIT:=5}"     # the browser's watch ends after TERM, or it is killed
: "${ANDROID_EMULATOR_QUIET_PAUSE:=5}"          # the quiet period before a snapshot is saved
# The limits of a phone that boots with no accelerator (INPUTS_ACCEL=none) take the
# place of the usual ones; the wait for the input focus needs no wider one, at most 6
# seconds. Measured in the x64 macOS machine: boot_completed after 368 to 878 seconds
# (a Xeon 6975P-C the fastest, an EPYC 7763 the slowest) and at most 293 for the
# broadcasts. The settling took at most 91 seconds where it ended, and once on the
# 7763 had not ended after 614; the row has about 44 minutes left for the phone
# there, and the phone is booted once, so the settling gets the room the boot and
# the broadcasts leave. No run has timed one adb call or a browser's page, so those
# two limits are wide guesses.
: "${ANDROID_EMULATOR_SOFTWARE_BOOT_LIMIT:=1800}"    # seconds to boot_completed
: "${ANDROID_EMULATOR_SOFTWARE_ADB_LIMIT:=300}"      # one adb call; not measured
: "${ANDROID_EMULATOR_SOFTWARE_SETTLE_LIMIT:=1200}"  # the services, settings and package manager answer
: "${ANDROID_EMULATOR_SOFTWARE_IDLE_LIMIT:=900}"     # the broadcasts of the boot are delivered
: "${ANDROID_EMULATOR_SOFTWARE_PAGE_LIMIT:=1800}"    # the browser loads a page; not measured
set -uo pipefail

SDK="${ANDROID_HOME:?ANDROID_HOME is not set}"
# avdmanager on Ubuntu 24.04 writes under $XDG_CONFIG_HOME/.android/avd while
# the emulator reads $HOME/.android/avd ("Unknown AVD name"). One home for
# both, the one the cache archives.
export ANDROID_AVD_HOME="$HOME/.android/avd"
mkdir -p "$ANDROID_AVD_HOME"
ADB="$SDK/platform-tools/adb"
SERIAL=emulator-5554
API="${INPUTS_API_LEVEL:?INPUTS_API_LEVEL is not set}"
# The phone's memory. It is part of the AVD cache keys in action.yml (ram2048):
# change both together, or a cached snapshot of the old phone is resumed.
RAM=2048M
TMP="${ANDROID_EMULATOR_TMP:-/tmp}"
here="$(cd "$(dirname "$0")" && pwd)"
# A phone with no accelerator boots many times slower. Its limits are set before the
# files below give theirs, and exported for the scripts this one starts; a limit the
# caller set stands.
accel_words=()
case "${INPUTS_ACCEL:-}" in
  "") ;;
  none)
    accel_words=(-accel off)
    export ANDROID_I_WANT_MY_TCG=yes  # the emulator refuses software emulation without it
    export ANDROID_EMULATOR_BOOT_LIMIT="${ANDROID_EMULATOR_BOOT_LIMIT:-$ANDROID_EMULATOR_SOFTWARE_BOOT_LIMIT}"
    export ANDROID_EMULATOR_ADB_LIMIT="${ANDROID_EMULATOR_ADB_LIMIT:-$ANDROID_EMULATOR_SOFTWARE_ADB_LIMIT}"
    export ANDROID_EMULATOR_SETTLE_LIMIT="${ANDROID_EMULATOR_SETTLE_LIMIT:-$ANDROID_EMULATOR_SOFTWARE_SETTLE_LIMIT}"
    export ANDROID_EMULATOR_IDLE_LIMIT="${ANDROID_EMULATOR_IDLE_LIMIT:-$ANDROID_EMULATOR_SOFTWARE_IDLE_LIMIT}"
    export ANDROID_EMULATOR_PAGE_LIMIT="${ANDROID_EMULATOR_PAGE_LIMIT:-$ANDROID_EMULATOR_SOFTWARE_PAGE_LIMIT}" ;;
  *) echo "::error::android-emulator: accel is empty or 'none', not '$INPUTS_ACCEL'" >&2; exit 1 ;;
esac
source "$here/android_emulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/settle.sh"
source "$here/adb_log.sh"
source "$here/../../../tool/ci/guard_lib.sh"
source "$here/phone_user.sh"
WATCHDOG="${ANDROID_EMULATOR_WATCHDOG:-$here/teardown_watchdog.sh}"
INSTALL_FIREFOX="${ANDROID_EMULATOR_INSTALL_FIREFOX:-$here/install_firefox_android.sh}"
BROWSER_PAGE="${ANDROID_EMULATOR_BROWSER_PAGE:-$here/browser_page.sh}"

# An adb command sent to a device that is neither up nor gone can wait without
# end (seen on a hosted runner at API 24 and 25: the wait for boot_completed sat
# in one adb call for eleven minutes, past its own limit), so no adb call of
# this script is made without `bounded`, from tool/ci/capability_lib.sh.
# Every adb call of this script, ended after ANDROID_EMULATOR_ADB_LIMIT when the device does
# not answer.
adb_() { bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$ADB" -s "$SERIAL" "$@"; }
# The same call, for a caller that captures what it prints.
adb_out() { bounded_out "$ANDROID_EMULATOR_ADB_LIMIT" "$ADB" -s "$SERIAL" "$@"; }

log() { echo "emulator.sh: $*"; }

# An AVD whose target says android-0 was made by an avdmanager that misread the
# level (see avdmanager_path.sh); such a phone is refused before it boots.
avd_target_ok() {
  local target
  target="$(sed -n 's/^target=//p' "$1" | tr -d '\r' | sed -n 1p)"
  if [ "$target" = android-0 ]; then
    echo "::error::android-emulator: the AVD's target is android-0, which an avdmanager that misreads API $API writes" >&2
    return 1
  fi
}

ensure_avd() {
  [ -f "$ANDROID_AVD_HOME/test.ini" ] && [ -d "$ANDROID_AVD_HOME/test.avd" ] && return 0  # passes: the AVD is already made
  local avdmgr tag pkg
  tag="$(bash "$here/image_tag.sh" "$API" "${INPUTS_IMAGE:-}")" || return 1
  pkg="system-images;android-${API};${tag};x86_64"
  avdmgr="$(bash "$here/avdmanager_path.sh")" || return 1
  log "creating AVD test from $pkg with $avdmgr"
  echo no | "$avdmgr" create avd --force -n test --abi x86_64 --package "$pkg" >/dev/null
  avd_target_ok "$ANDROID_AVD_HOME/test.ini" || return 1
  # avdmanager gives a phone with no device profile 96 MB of memory. Measured
  # on a hosted ubuntu-24.04 runner: with 96 MB level 37.0 stays offline; with
  # 4096 MB levels 24 and 25 answer adb's device list and nothing else; with
  # 1536, 2048 and 3072 MB levels 24, 25 and 37.0 all boot in under half a
  # minute. 2048 is the middle of what works.
  mkdir -p "$ANDROID_AVD_HOME/test.avd"
  printf 'hw.ramSize=%s\n' "$RAM" >> "$ANDROID_AVD_HOME/test.avd/config.ini"
  # An image a row names (google_apis) carries Google's apps, and a row on it
  # installs a browser: avdmanager's 800 MB of user data leaves no room for a
  # 140 MB APK ("Requested internal only, but not enough space", measured on
  # API 37.0). The image's tag is part of the AVD keys, so this size is too.
  if [ -n "${INPUTS_IMAGE:-}" ]; then
    printf 'disk.dataPartition.size=4096M\n' >> "$ANDROID_AVD_HOME/test.avd/config.ini"
  fi
}

# Starts the emulator with the given flags; returns at once.
launch() {
  log "launching with flags: ${*:-<none: save a quick-boot snapshot on kill>}"
  # -gpu swiftshader_indirect: left to choose, the emulator renders through the host's
  # Vulkan driver, and the Ubuntu runner's lavapipe (llvmpipe JIT) kills it with an illegal
  # instruction when the app's surfaces are torn down. SwiftShader is the software path for this.
  ${PHONE_USER:+as_phone} "$SDK/emulator/emulator" -port 5554 -avd test ${accel_words[@]+"${accel_words[@]}"} "$@" -gpu swiftshader_indirect \
    -no-window -noaudio -no-boot-anim \
    >"$TMP/emulator-stdout.log" 2>&1 &
  echo $! >"$TMP/emulator.pid"
}

# Stops the emulator and waits for its process, so a snapshot save finishes.
# The emulator process has exited: a pid that no longer answers kill -0.
emulator_gone() { ! kill -0 "$1" 2>/dev/null; }

stop() {
  adb_ emu kill >/dev/null 2>&1 || true
  local pid
  pid=$(cat "$TMP/emulator.pid" 2>/dev/null || true)
  if [ -n "$pid" ]; then
    WAIT_SUBJECT=android-emulator wait_until "$ANDROID_EMULATOR_STOP_LIMIT" "$ANDROID_EMULATOR_STOP_PAUSE" emulator_gone "$pid"
    phone_kill "$pid"
  fi
  bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$ADB" kill-server >/dev/null 2>&1 || true
  bounded "$ANDROID_EMULATOR_ADB_LIMIT" ${PHONE_USER:+as_phone} "$ADB" start-server >/dev/null 2>&1 || true
}

# The emulator process is still running; it exits at once on a bad AVD.
alive() {
  local pid
  pid=$(cat "$TMP/emulator.pid" 2>/dev/null || true)
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

crash_lines() { adb_ logcat -b crash -d 2>/dev/null | tail -60 || true; }
# What the phone itself saw when a step on it failed: a crash of its system or
# of an app.
crash_log() {
  echo "::group::the phone's crash log"
  guarded crash_lines
  echo "::endgroup::"
}

# The watch of the browser's screens beside the row's command. Job control gives
# it a process group of its own, so its end reaches its sleep and its adb call.
# It writes to a file: a process that held the step's output would keep the step
# alive. Nothing it does changes the command's result.
watch_pid=""
start_watch() {
  set -m
  bash "$BROWSER_PAGE" watch > "$TMP/browser-watch.log" 2>&1 < /dev/null &
  watch_pid=$!
  set +m
}

watch_gone() { ! kill -0 -- "-$watch_pid" 2>/dev/null; }

end_watch() {
  [ -n "$watch_pid" ] || return 0  # passes: no watch was started, or it has been ended
  kill -TERM -- "-$watch_pid" 2>/dev/null || true
  WAIT_SUBJECT="android-emulator: the watch of the browser" \
    wait_until "$ANDROID_EMULATOR_WATCH_STOP_LIMIT" "$ANDROID_EMULATOR_STOP_PAUSE" watch_gone || true
  kill -KILL -- "-$watch_pid" 2>/dev/null || true
  wait "$watch_pid" 2>/dev/null || true
  watch_pid=""
  rm -f test-results/.android-browser.part
}
trap end_watch EXIT

prepare() {
  ready_for_input || return 1
  adb_ shell input keyevent 82 || return 1
  adb_ shell settings put global window_animation_scale 0.0 || return 1
  adb_ shell settings put global transition_animation_scale 0.0 || return 1
  adb_ shell settings put global animator_duration_scale 0.0 || return 1
}

never_settled() {  # never_settled <words>: the phone is given up on, with what it and the emulator said
  echo "::error::android-emulator: $1" >&2
  tail -40 "$TMP/emulator-stdout.log"
  why_not_settled
  adb_log_report
  stop
  exit 1
}

cmd="${1:-}"
case "$cmd" in
  snapshot)
    ensure_avd || exit 1
    launch
    if ! settle; then
      echo "::error::android-emulator: the emulator never settled; no snapshot is saved" >&2
      tail -40 "$TMP/emulator-stdout.log"
      stop
      rm -rf "$ANDROID_AVD_HOME/test.avd/snapshots"
      exit 1
    fi
    # The framework keeps starting background work after the services are up;
    # a short quiet period keeps that out of the saved image.
    sleep "$ANDROID_EMULATOR_QUIET_PAUSE"
    stop
    [ -d "$ANDROID_AVD_HOME/test.avd/snapshots/default_boot" ] \
      || { echo "::error::android-emulator: the emulator exited without saving default_boot" >&2; tail -40 "$TMP/emulator-stdout.log"; exit 1; }
    log "snapshot default_boot saved"
    ;;
  run)
    [ $# -ge 2 ] || { echo "usage: emulator.sh run <command>"; exit 2; }
    ensure_avd || exit 1
    adb_log_mark "the emulator was started"
    if [ -n "${SNAP_FLAG:-}" ]; then launch "$SNAP_FLAG"; else launch; fi
    if ! settle; then
      # Nothing has run yet: a resumed snapshot that never settles is the
      # emulator's fault, so the same boot is never tried twice. A cold boot
      # ignores the snapshot. With no accelerator there is no snapshot, and the
      # second boot would be the first again, paid out of the same row's time.
      if [ "${INPUTS_ACCEL:-}" = none ]; then
        never_settled "the emulator did not settle; with no accelerator the boot was cold already, so it is not booted again"
      fi
      echo "::warning::the emulator did not settle; booting once more, cold"
      tail -40 "$TMP/emulator-stdout.log"
      stop
      adb_log_mark "the emulator was started"
      launch -no-snapshot
      settle || never_settled "the emulator did not settle on a cold boot either"
    fi
    adb_log_mark "the phone had settled"
    prepare || { echo "::error::android-emulator: the emulator rejected input or settings after settling" >&2; why_no_input; adb_log_report; stop; exit 1; }
    if [ "${INPUTS_FIREFOX_ANDROID:-false}" = true ]; then
      bash "$INSTALL_FIREFOX" || { crash_log; adb_log_report; stop; exit 1; }
    fi
    bash "$BROWSER_PAGE" prove || { crash_log; adb_log_report; stop; exit 1; }
    start_watch
    # The command finds adb on its path, as on a developer's machine: the
    # runner image's SDK keeps it in platform-tools, which is not on the path.
    PATH="$SDK/platform-tools:$PATH" bash "$here/../../row-run/row_limit.sh" bash "$WATCHDOG" "$2"
    status=$?
    end_watch
    if [ "$status" = 0 ]; then rm -f test-results/android-browser-screen-*.png; fi
    if [ "$status" != 0 ] && alive; then
      crash_log
      # The report never changes the result, which is the command's.
      bash "$BROWSER_PAGE" report || log "the browser's report could not be made"
    fi
    if ! alive; then
      echo "::error::android-emulator: the emulator process exited while the command ran; its last output:" >&2
      tail -80 "$TMP/emulator-stdout.log"
      dmesg 2>/dev/null | tail -20 || true
    fi
    if [ "$status" != 0 ]; then adb_log_report; fi
    stop
    exit "$status"  # passes: the status of the boot wait that stopped the emulator
    ;;
  *)
    echo "usage: emulator.sh snapshot | run <command>"
    exit 2
    ;;
esac
