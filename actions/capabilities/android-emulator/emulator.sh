#!/usr/bin/env bash
# The Android emulator on Linux and macOS: boot, wait until the framework has
# settled, then either save a snapshot or run a command.
#
#   emulator.sh snapshot          cold boot, settle, kill: the kill saves the
#                                 quick-boot snapshot the cache archives
#   emulator.sh run <command>     boot (from the snapshot when there is one),
#                                 settle, unlock, animations off, run <command>
#                                 through teardown_watchdog.sh, kill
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
#   ANDROID_EMULATOR_BOOT_SECONDS     time to boot_completed (default 600)
#   ANDROID_EMULATOR_SETTLE_SECONDS   time to settle after it (default 300)
#   ANDROID_EMULATOR_ADB_SECONDS      the longest one adb call may take (default 20)
#   ANDROID_EMULATOR_WATCHDOG         the script that runs the command (default
#                             teardown_watchdog.sh beside this file)
#   ANDROID_EMULATOR_INSTALL_FIREFOX  the script that installs Firefox (default
#                             install_firefox_android.sh beside this file)
#
# Why settle, not sys.boot_completed: that property reads 1 when init has
# started the framework, while system_server is still publishing services.
# A command sent then fails with "No service published for: input", and a
# snapshot saved then holds a half-started system that every later run
# resumes: input never appears, or the guest drops off adb minutes later.
# So both commands wait for the services and the package manager first.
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
BOOT_SECONDS="${ANDROID_EMULATOR_BOOT_SECONDS:-600}"
SETTLE_SECONDS="${ANDROID_EMULATOR_SETTLE_SECONDS:-300}"
# The phone's memory. It is part of the AVD cache keys in action.yml (ram2048,
# ram3072 on a named image): change both together, or a cached snapshot of the
# old phone is resumed. An image a row names carries Google's apps, whose work
# after the boot takes the package service down on 2048 MB (measured on API
# 37.0 google_apis: "Can't find service: package" after the phone settled, and
# an install ended by "Broken pipe"); 3072 MB boots 37.0 as fast.
RAM=2048M
RAM_NAMED_IMAGE=3072M
if [ -n "${INPUTS_IMAGE:-}" ]; then RAM="$RAM_NAMED_IMAGE"; fi
ADB_SECONDS="${ANDROID_EMULATOR_ADB_SECONDS:-20}"
TMP="${ANDROID_EMULATOR_TMP:-/tmp}"
here="$(cd "$(dirname "$0")" && pwd)"
WATCHDOG="${ANDROID_EMULATOR_WATCHDOG:-$here/teardown_watchdog.sh}"
INSTALL_FIREFOX="${ANDROID_EMULATOR_INSTALL_FIREFOX:-$here/install_firefox_android.sh}"

# Runs a command and ends it after <seconds>, returning 124 then. An adb
# command sent to a device that is neither up nor gone can wait without end
# (seen on a hosted runner at API 24 and 25: the wait for boot_completed sat
# in one adb call for eleven minutes, past its own limit), so no adb call of
# this script is made without it.
bounded() {
  local secs="$1" pid end
  shift
  "$@" &
  pid=$!
  end=$((SECONDS + secs))
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$end" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 124
    fi
    sleep 0.1
  done
  wait "$pid"
}

# Every adb call of this script, ended after ADB_SECONDS when the device does
# not answer.
adb_() { bounded "$ADB_SECONDS" "$ADB" -s "$SERIAL" "$@"; }

log() { echo "emulator.sh: $*"; }

ensure_avd() {
  [ -f "$ANDROID_AVD_HOME/test.ini" ] && [ -d "$ANDROID_AVD_HOME/test.avd" ] && return 0
  local avdmgr tag pkg
  tag="$(bash "$here/image_tag.sh" "$API" "${INPUTS_IMAGE:-}")" || return 1
  pkg="system-images;android-${API};${tag};x86_64"
  avdmgr="$(find "$SDK/cmdline-tools" -path '*/bin/avdmanager' -type f | sed -n 1p)"
  [ -n "$avdmgr" ] || { echo "::error::android-emulator: avdmanager not found under $SDK/cmdline-tools" >&2; return 1; }
  log "creating AVD test from $pkg"
  echo no | "$avdmgr" create avd --force -n test --abi x86_64 --package "$pkg" >/dev/null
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
  # -gpu swiftshader_indirect: left to choose, the emulator renders through
  # the host's Vulkan driver, and the Ubuntu runner's lavapipe (llvmpipe
  # JIT) kills the emulator with an illegal instruction when the app's
  # surfaces are torn down. SwiftShader is the software path made for this.
  "$SDK/emulator/emulator" -port 5554 -avd test "$@" -gpu swiftshader_indirect \
    -no-window -noaudio -no-boot-anim \
    >"$TMP/emulator-stdout.log" 2>&1 &
  echo $! >"$TMP/emulator.pid"
}

# Stops the emulator and waits for its process, so a snapshot save finishes.
stop() {
  adb_ emu kill >/dev/null 2>&1 || true
  local pid waited=0
  pid=$(cat "$TMP/emulator.pid" 2>/dev/null || true)
  while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$waited" -lt 60 ]; do
    sleep 1; waited=$((waited + 1))
  done
  if [ -n "$pid" ]; then kill -9 "$pid" 2>/dev/null || true; fi
  "$ADB" kill-server >/dev/null 2>&1 || true
  "$ADB" start-server >/dev/null 2>&1 || true
}

# The emulator process is still running; it exits at once on a bad AVD.
alive() {
  local pid
  pid=$(cat "$TMP/emulator.pid" 2>/dev/null || true)
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

service_up() { adb_ shell service check "$1" 2>/dev/null | grep "Service $1: found" >/dev/null; }
# The settings command answers. prepare switches animations off through it;
# Android 7 has no service named settings (its command reads the provider),
# so what is waited for is the command itself, which every level has.
settings_answer() {
  case "$(adb_ shell settings get global airplane_mode_on 2>/dev/null | tr -d '\r')" in
    0|1|null) return 0 ;;
    *) return 1 ;;
  esac
}

# What the device says about itself when it did not settle: the last word of
# the reason is never enough to tell a slow boot from a service that this
# API level does not have.

why_not_settled() {
  echo "::group::the device, when it did not settle"
  grep -E '^(hw\.ramSize|hw\.cpu\.ncore|vm\.heapSize|disk\.dataPartition\.size|hw\.lcd\.|image\.sysdir\.1|tag\.id)' "$ANDROID_AVD_HOME/test.avd/config.ini" 2>/dev/null || true
  adb_ devices -l 2>&1 || true
  if [ "$(adb_ get-state 2>/dev/null | tr -d '\r')" = device ]; then
    adb_ shell getprop 2>/dev/null | grep -E 'ro\.build\.version\.(sdk|release)|sys\.boot_completed|init\.svc\.(bootanim|zygote|surfaceflinger|system_server)|ro\.product\.cpu\.abi\]' || true
    adb_ shell service list 2>/dev/null | sed -n 1,200p || true
    adb_ logcat -d -t 80 2>/dev/null || true
  else
    echo "the device does not answer adb, so it is not asked anything more"
  fi
  echo "::endgroup::"
}

# Booted and settled within the time limits, or returns 1 with the reason.
settle() {
  local start=$SECONDS svc
  until [ "$(adb_ shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
    alive || { log "the emulator exited after $((SECONDS - start))s"; return 1; }
    [ $((SECONDS - start)) -lt "$BOOT_SECONDS" ] || { log "no boot_completed in ${BOOT_SECONDS}s"; return 1; }
    sleep 2
  done
  log "boot_completed after $((SECONDS - start))s"
  start=$SECONDS
  for svc in package activity input window; do
    until service_up "$svc"; do
      [ $((SECONDS - start)) -lt "$SETTLE_SECONDS" ] || { log "service $svc not published in ${SETTLE_SECONDS}s"; return 1; }
      sleep 1
    done
  done
  until settings_answer; do
    [ $((SECONDS - start)) -lt "$SETTLE_SECONDS" ] || { log "the settings command did not answer in ${SETTLE_SECONDS}s"; return 1; }
    sleep 1
  done
  # The boot animation is over: its service has stopped, or never ran (level
  # 37.0 started with -no-boot-anim has no such service at all, so the
  # property is empty there).
  until [ "$(adb_ shell getprop init.svc.bootanim 2>/dev/null | tr -d '\r')" != running ] \
    && adb_ shell pm path android 2>/dev/null | grep '^package:' >/dev/null; do
    [ $((SECONDS - start)) -lt "$SETTLE_SECONDS" ] || { log "the package manager did not answer in ${SETTLE_SECONDS}s"; return 1; }
    sleep 1
  done
  log "settled after $((SECONDS - start))s more"
}

# What the phone itself saw when a step on it failed: a crash of its system or
# of an app.
crash_log() {
  echo "::group::the phone's crash log"
  adb_ logcat -b crash -d 2>/dev/null | tail -60 || true
  echo "::endgroup::"
}

prepare() {
  adb_ shell input keyevent 82 || return 1
  adb_ shell settings put global window_animation_scale 0.0 || return 1
  adb_ shell settings put global transition_animation_scale 0.0 || return 1
  adb_ shell settings put global animator_duration_scale 0.0 || return 1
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
    sleep 5
    stop
    [ -d "$ANDROID_AVD_HOME/test.avd/snapshots/default_boot" ] \
      || { echo "::error::android-emulator: the emulator exited without saving default_boot" >&2; tail -40 "$TMP/emulator-stdout.log"; exit 1; }
    log "snapshot default_boot saved"
    ;;
  run)
    [ $# -ge 2 ] || { echo "usage: emulator.sh run <command>"; exit 2; }
    ensure_avd || exit 1
    if [ -n "${SNAP_FLAG:-}" ]; then launch "$SNAP_FLAG"; else launch; fi
    if ! settle; then
      # Nothing has run yet: a resumed snapshot that never settles is the
      # emulator's fault, so the same boot is never tried twice. A cold boot
      # ignores the snapshot.
      echo "::warning::the emulator did not settle; booting once more, cold"
      tail -40 "$TMP/emulator-stdout.log"
      stop
      launch -no-snapshot
      settle || { echo "::error::android-emulator: the emulator did not settle on a cold boot either" >&2; tail -40 "$TMP/emulator-stdout.log"; why_not_settled; stop; exit 1; }
    fi
    prepare || { echo "::error::android-emulator: the emulator rejected input or settings after settling" >&2; stop; exit 1; }
    if [ "${INPUTS_FIREFOX_ANDROID:-false}" = true ]; then
      bash "$INSTALL_FIREFOX" || { crash_log; stop; exit 1; }
    fi
    # The command finds adb on its path, as on a developer's machine: the
    # runner image's SDK keeps it in platform-tools, which is not on the path.
    PATH="$SDK/platform-tools:$PATH" bash "$WATCHDOG" "$2"
    status=$?
    if [ "$status" != 0 ] && alive; then crash_log; fi
    if ! alive; then
      echo "::error::android-emulator: the emulator process exited while the command ran; its last output:" >&2
      tail -80 "$TMP/emulator-stdout.log"
      dmesg 2>/dev/null | tail -20 || true
    fi
    stop
    exit "$status"
    ;;
  *)
    echo "usage: emulator.sh snapshot | run <command>"
    exit 2
    ;;
esac
