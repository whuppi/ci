#!/usr/bin/env bash
# What a booted device must take before a command runs on it: an unlock key and
# the animations off; and what the device saw when a step on it failed.
#
# Sourced by emulator.sh and windows_emulator.sh beside it, never run. Each
# gives adb_, one adb call ended after ANDROID_EMULATOR_ADB_LIMIT.
#
# The calls are waited for like any other sign of readiness, never run once: a
# device can have published the input service and still not take a key. On
# Android 11, `input` starts a new Java program on the device for every call,
# and it returns only when a window has finished the event. Every call may be
# repeated without harm.

# prepare_once: 0 when the device took all four; else 1, and PREPARE_FAILED
# names the call that was not taken.
prepare_once() {
  local call words
  for call in "input keyevent 82" \
    "settings put global window_animation_scale 0.0" \
    "settings put global transition_animation_scale 0.0" \
    "settings put global animator_duration_scale 0.0"; do
    read -r -a words <<< "$call"
    PREPARE_FAILED="adb shell $call"
    adb_ shell "${words[@]}" || return 1
  done
}

# What the phone itself saw when a step on it failed: a crash of its system or
# of an app.
crash_log() {
  echo "::group::the phone's crash log"
  adb_ logcat -b crash -d 2>/dev/null | tail -60 || true
  echo "::endgroup::"
}

# prepare_failed: the line that names the call of the last prepare_once.
prepare_failed() {
  echo "::error::android-emulator: the last call not taken: ${PREPARE_FAILED:-none was made} (a call is ended after ${ANDROID_EMULATOR_ADB_LIMIT}s)" >&2
}
