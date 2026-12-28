#!/usr/bin/env bash
# The Android emulator on a Windows runner (Git bash): install the SDK, create
# the AVD, boot, wait until the services exist, run the caller's command, kill.
#
#   windows_emulator.sh install   install the SDK packages the emulator needs
#   windows_emulator.sh run       create the AVD when it is missing, boot, disable the
#                        animations, run the command
#   windows_emulator.sh kill      stop the emulator
#
# The reactivecircus action does not support Windows, so this replicates its
# exact sequence: always install the SDK, conditionally create the AVD, boot,
# disable animations, run the script, kill.
# Source: ReactiveCircus/android-emulator-runner v2
#   sdk-installer.ts → installAndroidSdk() — always runs
#   emulator-manager.ts → createAvd() — skips if AVD exists
#   emulator-manager.ts → launchEmulator() — boot + poll
#
# Env: ANDROID_HOME and, per phase:
#   install  INPUTS_API_LEVEL, INPUTS_IMAGE (the image's tag; empty is image_tag.sh's rule)
#   run      INPUTS_API_LEVEL, INPUTS_IMAGE, INPUTS_COLD_BOOT ("true" ignores the
#            snapshot), AVD_RESTORED ("true" when the AVD cache hit), INPUTS_SCRIPT,
#            INPUTS_FIREFOX_ANDROID ("true" is refused: Firefox is installed on
#            Linux and macOS only)
#
# Overrides for the offline test (windows_emulator_test.sh); each default is what a runner
# uses, so nothing changes when they are unset:
#   ANDROID_EMULATOR_BOOT_LIMIT      time to boot_completed (android_emulator_limits.sh, default 600)
#   ANDROID_EMULATOR_RETRY_PAUSE     seconds between stopping a hung emulator and the
#                            cold boot that follows (block below, default 5)
#   ANDROID_EMULATOR_SERVICE_LIMIT   seconds to wait for a system service (block below, default 60)
: "${ANDROID_EMULATOR_RETRY_PAUSE:=5}"    # seconds between stopping a hung emulator and the cold boot
: "${ANDROID_EMULATOR_SERVICE_LIMIT:=60}" # seconds to wait for a system service to publish
: "${ANDROID_EMULATOR_SERVICE_PAUSE:=1}"  # seconds between looks for a system service
set -eo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/android_emulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/adb_log.sh"

# One adb call to the emulator, and the same for a caller that captures what it
# prints. A device that does not answer keeps a call for ever. SDK is set by the
# phase that runs.
export BOUNDED_SUBJECT=android-emulator
adb_() { bounded "$ANDROID_EMULATOR_ADB_LIMIT" "$SDK/platform-tools/adb" -s emulator-5554 "$@"; }
adb_out() { bounded_out "$ANDROID_EMULATOR_ADB_LIMIT" "$SDK/platform-tools/adb" -s emulator-5554 "$@"; }

# The probes of boot and service waits, read by wait_until: 0 when done, 1 when
# not yet.
windows_booted() {
  [ "$(adb_out shell getprop sys.boot_completed 2>/dev/null || true)" = "1" ]
}

windows_service() {
  adb_ shell service check "$1" 2>/dev/null | grep "Service $1:" > /dev/null || return 1
}

# Step 1: Install SDK (always — matches action's installAndroidSdk)
install() {
  SDK="$(cygpath "$ANDROID_HOME")"
  # Windows ships the launcher as bin/sdkmanager.bat; match the bin/
  # path (a name glob also matches lib/sdkmanager-classpath.jar).
  SDKMGR="$(find "$SDK/cmdline-tools" -path '*/bin/sdkmanager.bat' -type f | sed -n 1p)"
  [ -n "$SDKMGR" ] || { echo "::error::android-emulator: sdkmanager.bat not found under $SDK/cmdline-tools" >&2; exit 1; }
  TAG="$(bash "$here/image_tag.sh" "$INPUTS_API_LEVEL" "${INPUTS_IMAGE:-}")"
  yes | "$SDKMGR" --licenses > /dev/null 2>&1 || true
  "$SDKMGR" --install \
    "build-tools;36.0.0" \
    "platform-tools" \
    "platforms;android-${INPUTS_API_LEVEL}" \
    "emulator" \
    "system-images;android-${INPUTS_API_LEVEL};${TAG};x86_64" > /dev/null
}

# Step 2: Create AVD + boot + disable animations + run + kill
run() {
  if [ "${INPUTS_FIREFOX_ANDROID:-false}" = true ]; then
    echo "::error::android-emulator: firefox-android is installed on Linux and macOS only; this Windows run does not install it" >&2
    exit 1
  fi
  SDK="$(cygpath "$ANDROID_HOME")"

  # Create AVD if it doesn't exist (matches action's createAvd
  # with force-avd-creation: false — checks avd directory).
  AVD_DIR="$HOME/.android/avd/test.avd"
  if [ ! -d "$AVD_DIR" ]; then
    AVDMGR="$(bash "$here/avdmanager_path.sh" bat)" || exit 1
    TAG="$(bash "$here/image_tag.sh" "$INPUTS_API_LEVEL" "${INPUTS_IMAGE:-}")"
    echo no | "$AVDMGR" create avd --force -n test \
      --package "system-images;android-${INPUTS_API_LEVEL};${TAG};x86_64"
    # android-0 is what an avdmanager that misreads the level writes (see
    # avdmanager_path.sh); such a phone is refused before it boots.
    if grep -qx 'target=android-0' "$HOME/.android/avd/test.ini" 2>/dev/null; then
      echo "::error::android-emulator: the AVD's target is android-0, which an avdmanager that misreads API $INPUTS_API_LEVEL writes" >&2
      exit 1
    fi
  fi

  # Boot emulator (matches action's launchEmulator). A restored
  # snapshot resumes and is never re-saved (-no-snapshot-save); a
  # miss cold-boots with snapshots ON so `emu kill` writes the
  # quick-boot snapshot the save step archives — the Linux/macOS
  # generate step does the same through the action. cold-boot: true
  # ignores the snapshot entirely.
  if [ "$INPUTS_COLD_BOOT" = "true" ]; then
    SNAP_FLAG="-no-snapshot"
  elif [ "$AVD_RESTORED" = "true" ]; then
    SNAP_FLAG="-no-snapshot-save"
  else
    SNAP_FLAG=""
  fi
  echo "snapshot flag: ${SNAP_FLAG:-<save quick-boot snapshot on kill>}"

  # Launch and poll for boot (matches action's adb wait loop).
  boot() {
    "$SDK/emulator/emulator" -port 5554 -avd test \
      $1 -no-window -noaudio -no-boot-anim &
    local start=$SECONDS
    WAIT_SUBJECT="no boot_completed" wait_until "$ANDROID_EMULATOR_BOOT_LIMIT" "$ANDROID_EMULATOR_BOOT_PAUSE" windows_booted || return 1
    echo "Emulator booted in $((SECONDS - start))s."
    return 0
  }
  # A boot can hang with no error (a resumed snapshot most often), and
  # nothing has run yet, so the emulator is stopped and booted once
  # more, cold, before the job fails.
  if ! boot "$SNAP_FLAG"; then
    echo "::warning::the emulator did not boot in ${ANDROID_EMULATOR_BOOT_LIMIT}s; booting once more, cold"
    adb_ emu kill >/dev/null 2>&1 || true
    sleep "$ANDROID_EMULATOR_RETRY_PAUSE"
    taskkill //F //IM qemu-system-x86_64.exe >/dev/null 2>&1 || true
    taskkill //F //IM emulator.exe >/dev/null 2>&1 || true
    boot -no-snapshot || { echo "::error::android-emulator: Emulator boot timeout, twice" >&2; exit 1; }
  fi

  # sys.boot_completed flips when the kernel is up, but system
  # services (input, settings) publish to ServiceManager a moment
  # later. Sending input/settings commands before then fails with
  # "Can't find service" and aborts the job (reactivecircus#432).
  # Wait for each service to actually exist first.
  wait_for_service() {
    local svc="$1"
    WAIT_SUBJECT="service '$svc' not published" wait_until "$ANDROID_EMULATOR_SERVICE_LIMIT" "$ANDROID_EMULATOR_SERVICE_PAUSE" windows_service "$svc" ||
      echo "::warning::service '$svc' never published"
  }

  # Disable animations (matches action's disableAnimations).
  wait_for_service input
  adb_ shell input keyevent 82
  wait_for_service settings
  adb_ shell settings put global window_animation_scale 0.0
  adb_ shell settings put global transition_animation_scale 0.0
  adb_ shell settings put global animator_duration_scale 0.0

  # Run the user's script through bash -c so the string is parsed as a
  # command (mirrors the Linux/macOS teardown_watchdog.sh path). An unquoted
  # ${INPUTS_SCRIPT} would word-split but leave any quote chars literal,
  # so a quoted make target would reach make with the quotes attached.
  local status=0
  adb_log_mark "the phone had settled"
  bash "$here/../../row-run/row_limit.sh" bash -c "$INPUTS_SCRIPT" || status=$?
  if [ "$status" != 0 ]; then adb_log_report; fi
  return "$status"  # passes: the status of the row's command
}

# Cleanup
kill_emulator() {
  SDK="$(cygpath "$ANDROID_HOME")"
  adb_ emu kill || true
}

case "${1:-}" in
  install) install ;;
  run) run ;;
  kill) kill_emulator ;;
  *) echo "usage: windows_emulator.sh install | run | kill" >&2; exit 2 ;;
esac
