#!/usr/bin/env bash
# Waits for an Android emulator to settle after its boot, in one window.
#
# Sourced by emulator.sh beside it, never run. It uses adb_, alive and log from
# emulator.sh, and wait_until, clock_at and clock_left from tool/ci/wait_lib.sh.
#
# Why settle, not sys.boot_completed: that property reads 1 when init has
# started the framework, while system_server is still publishing services.
# A command sent then fails with "No service published for: input", and a
# snapshot saved then holds a half-started system that every later run
# resumes: input never appears, or the guest drops off adb minutes later.
# So both commands wait for the services and the package manager first.
: "${ANDROID_EMULATOR_SETTLE_PAUSE:=1}"         # seconds between looks at the services and settings

service_up() { adb_ shell service check "$1" 2>/dev/null | grep "Service $1: found" >/dev/null; }
# The settings command answers. prepare switches animations off through it;
# Android 7 has no service named settings (its command reads the provider),
# so what is waited for is the command itself, which every level has.
settings_answer() {
  case "$(adb_out shell settings get global airplane_mode_on 2>/dev/null | tr -d '\r')" in
    0|1|null) return 0 ;;  # passes: a probe answers yes: the command answered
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
  if [ "$(adb_out get-state 2>/dev/null | tr -d '\r')" = device ]; then
    adb_ shell getprop 2>/dev/null | grep -E 'ro\.build\.version\.(sdk|release)|sys\.boot_completed|init\.svc\.(bootanim|zygote|surfaceflinger|system_server)|ro\.product\.cpu\.abi\]' || true
    adb_ shell service list 2>/dev/null | sed -n 1,200p || true
    adb_ logcat -d -t 80 2>/dev/null || true
  else
    echo "the device does not answer adb, so it is not asked anything more"
  fi
  echo "::endgroup::"
}

# The probes of settle(), read by wait_until: 0 when the step is done, 1 when it
# is not yet, and 2 when the emulator process has died, which ends the wait at
# once with the line that says so.
emulator_running() {
  alive && return 0  # passes: a probe answers yes: the emulator runs
  return 2
}

boot_probe() {
  emulator_running || return 2
  [ "$(adb_out shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] || return 1
}

service_probe() {
  emulator_running || return 2
  service_up "$1" || return 1
}

settings_probe() {
  emulator_running || return 2
  settings_answer || return 1
}

# The boot animation is over: its service has stopped, or never ran (level 37.0
# started with -no-boot-anim has no such service at all, so the property is
# empty there), and the package manager answers.
package_probe() {
  emulator_running || return 2
  [ "$(adb_out shell getprop init.svc.bootanim 2>/dev/null | tr -d '\r')" != running ] || return 1
  adb_ shell pm path android 2>/dev/null | grep '^package:' > /dev/null || return 1
}

focus_probe() {
  emulator_running || return 2
  adb_ shell dumpsys window 2>/dev/null | grep 'mCurrentFocus=Window{' >/dev/null || return 1
}

# One wait for the boot's broadcasts, ended at the seconds given.
ask_idle() {
  local limit="$1"
  bounded_out "$limit" "$ADB" -s "$SERIAL" shell am wait-for-broadcast-idle
}

# Settled services are not yet a phone that takes input: after a boot, or a
# resumed snapshot, a slow guest is still delivering the boot's broadcasts and
# may have no window to give an event to, and `input` then waits for one. So
# before the first input the broadcasts are idle and a window has the focus.
# `am wait-for-broadcast-idle` exists from API 26; below it there is no such
# command and the focused window is the signal.
ready_for_input() {
  local start=$SECONDS
  if [ "${API%%.*}" -ge 26 ]; then
    # A busy guest can end the call with an error long before the limit, so it is
    # asked again until the deadline, and what it said is kept for the reader.
    local deadline said status tries=0 last=""
    deadline="$(clock_at "$ANDROID_EMULATOR_IDLE_LIMIT")"
    while :; do
      status=0
      tries=$((tries + 1))
      said="$(ask_idle "$(clock_left "$deadline")" 2>&1)" || status=$?
      [ "$status" != 0 ] || break
      said="$(grep -v '^ *$' <<< "$said" | tail -n 1)"
      # A call the deadline cut says nothing of the phone; the answer before it does.
      if [ "$status" != 124 ] || [ -z "$last" ]; then last="ended with $status: ${said:-it said nothing}"; fi
      if clock_past "$(clock_at)" "$deadline"; then
        echo "::error::android-emulator: the broadcasts of the boot were not delivered: 'am wait-for-broadcast-idle' did not succeed in $((SECONDS - start)) seconds of the $ANDROID_EMULATOR_IDLE_LIMIT given, over $tries tries; the last answer $last" >&2
        return 1
      fi
      log "am wait-for-broadcast-idle $last, after $((SECONDS - start))s; it is asked again"
      sleep "$ANDROID_EMULATOR_SETTLE_PAUSE"
    done
    log "broadcasts idle after $((SECONDS - start))s"
  fi
  start=$SECONDS
  if ! settle_step "no window has the input focus" "$ANDROID_EMULATOR_FOCUS_LIMIT" "$ANDROID_EMULATOR_SETTLE_PAUSE" focus_probe; then
    echo "::error::android-emulator: no window took the input focus" >&2
    return 1
  fi
  log "a window has the focus after $((SECONDS - start))s"
}

# What the machine and the device say when the phone did not take input.
why_no_input() {
  echo "::group::the machine and the device, when input was not taken"
  echo "host load: $(uptime | sed 's/.*load average[s]*: *//')"
  host_acceleration
  echo "focused window:"
  adb_ shell dumpsys window 2>/dev/null | grep -E 'mCurrentFocus|mFocusedApp' || echo "the device gave none"
  echo "device load: $(adb_out shell uptime 2>/dev/null | tr -d '\r')"
  echo "the emulator's log:"
  tail -200 "$TMP/emulator-stdout.log"
  echo "::endgroup::"
}

# What the host offers the emulator to run x86_64 on.
host_acceleration() {
  case "$(uname -s)" in
    Darwin) sysctl kern.hv_support || true ;;
    *) ls -l /dev/kvm || true ;;
  esac
}

# settle_step <subject> <limit> <pause> <probe> [args]: one wait of settle(). The
# probe's output is discarded by wait_until, so a probe that reports the emulator
# gone (status 2) is named here, and the step ends with that status.
settle_step() {
  local subject="$1" limit="$2" pause="$3" status=0
  shift 3
  WAIT_SUBJECT="$subject" wait_until "$limit" "$pause" "$@" || status=$?
  if [ "$status" = 2 ]; then log "the emulator exited"; fi
  return "$status"  # passes: the status of the wait it ran
}

# Booted and settled within the time limits, or returns 1 with the reason. The
# services, the settings and the package manager share one window, opened once
# boot_completed is seen; each step is waited for with the time left in it, and
# its expiry line names the step.
settle() {
  local start=$SECONDS svc deadline
  settle_step "no boot_completed" "$ANDROID_EMULATOR_BOOT_LIMIT" "$ANDROID_EMULATOR_BOOT_PAUSE" boot_probe || return 1
  log "boot_completed after $((SECONDS - start))s"
  start=$SECONDS
  deadline="$(clock_at "$ANDROID_EMULATOR_SETTLE_LIMIT")"
  # The steps share one window, so a step's own seconds say little without it.
  local window="in what was left of the $ANDROID_EMULATOR_SETTLE_LIMIT s for the settling"
  for svc in package activity input window; do
    settle_step "service $svc not published $window" "$(clock_left "$deadline")" "$ANDROID_EMULATOR_SETTLE_PAUSE" service_probe "$svc" || return 1
  done
  settle_step "the settings command did not answer $window" "$(clock_left "$deadline")" "$ANDROID_EMULATOR_SETTLE_PAUSE" settings_probe || return 1
  settle_step "the package manager did not answer $window" "$(clock_left "$deadline")" "$ANDROID_EMULATOR_SETTLE_PAUSE" package_probe || return 1
  log "settled after $((SECONDS - start))s more"
}
