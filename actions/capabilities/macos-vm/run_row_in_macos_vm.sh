#!/usr/bin/env bash
# Runs a row's make target inside the virtual machine boot_macos_vm.sh started, and
# passes on its exit code.
#
# In order: the row's keys are checked (guest_macos_setup.sh --check), so a key the
# guest cannot serve is red before anything is copied; the current folder goes to
# /Users/runner/work/<its name> and this action's ci tree to /Users/runner/ci, by tar
# over ssh, since the guest has no /home to keep the host's paths in;
# guest_macos_setup.sh sets up in the guest what the keys ask for; then the target runs
# under the row's time limit (actions/row-run/row_limit.sh), after `flutter doctor` and
# with the env the setup wrote. A row with an iOS simulator runs under the capability's
# launch watchdog. run_target_in_macos_vm.sh runs it, judges its end and brings the
# guest's test-results folder back.
#
# A row with an Android phone builds and tests in the guest, and its phone runs here on
# the Linux host under KVM, since a phone inside the guest would be a machine in a machine
# in a machine. The android-emulator capability's own scripts install it, boot it, install
# Firefox, watch its screen and judge the reports; their command is the target in the
# guest, which reaches the phone by adb over the network (guest_phone.sh).
#
# A row with `android-accel: none` boots its phone in the guest instead, with no
# accelerator, by emulator.sh as on a hosted Mac: the Mac's own boot of a phone. Nothing
# runs on the host but this script; the host's command line tools go into the guest.
#
# Input by environment:
#   MACOS_VM_DIR      the state folder of the machine (default $RUNNER_TEMP/macos-vm)
#   ROW_<KEY>         the row's value of every read key of tool/row_keys.txt; an unset
#                     one has that file's default, so fvm is on unless ROW_FVM is false
#   ARGS_FILE         a file with one word for make per line, may be empty or unset
#   ROW_TIMEOUT       the row's timeout in minutes (required)
#   INPUTS_ENV_FILE   the env file of actions/row-setup, which holds setup's start
#                     clock; when empty, the time counts from this script's start
#
# The limits boot_macos_vm.sh was given are read from the state folder, so a slow
# machine's limits are named once; one that is set for this script goes first.
#
# Usage: run_row_in_macos_vm.sh <make target> [<word for make>...]
set -euo pipefail

unset MACOS_VM_IMAGE_KEY
here="$(cd "$(dirname "$0")" && pwd)"
target="${1:?usage: run_row_in_macos_vm.sh <make target> [<word for make>...]}"
shift
state="${MACOS_VM_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macos-vm}"
[ -f "$state/pid" ] || { echo "::error::macos-vm: no virtual machine in $state; run boot_macos_vm.sh first" >&2; exit 1; }
vm="$(cd "$state" && pwd)"
# shellcheck source=/dev/null
if [ -f "$vm/limits.sh" ]; then source "$vm/limits.sh"; fi
: "${MACOS_VM_COPY_LIMIT:=600}"      # seconds one copy into the guest may take
: "${MACOS_VM_SETUP_LIMIT:=2400}"    # seconds the setup of the row's keys may take
source "$here/macos_vm_lib.sh"

words=()
if [ -n "${ARGS_FILE:-}" ]; then
  while IFS= read -r word; do words+=("$word"); done < "$ARGS_FILE"
fi
words+=("$@")

env_file="${INPUTS_ENV_FILE:-}"
if [ -z "$env_file" ]; then
  env_file="$vm/clock.sh"
  printf 'export SETUP_START_CLOCK=%s\n' "$(clock_at)" > "$env_file"
fi

bash "$here/guest_macos_setup.sh" --check

phone="${ROW_ANDROID_EMULATOR:-false}"
android="$here/../android-emulator"
guest_phone=false
if [ "$phone" = true ] && [ "${ROW_ANDROID_ACCEL:-}" = none ]; then phone=false guest_phone=true; fi
if [ "$phone" = true ]; then
  : "${ANDROID_HOME:?run_row_in_macos_vm.sh: the row has an Android phone, and the host has no ANDROID_HOME}"
  export INPUTS_API_LEVEL="${ROW_API_LEVEL:-30}" INPUTS_IMAGE="${ROW_ANDROID_EMULATOR_IMAGE:-}"
  # The phone beside the machine runs as the machine's user, so it is no way around
  # the machine's closed way to this runner.
  source "$android/phone_user.sh"
  phone_beside_machine
  # The server makes the key that the phone and the guest will share.
  bash "$android/adb_start.sh"
  RESULT_FILE="" bash "$android/emulator_version.sh"
fi

run="row-$$-$RANDOM"
work="$(pwd)"
guest_work="/Users/runner/work/$(basename "$work")"
guest_work_q="$(printf '%q' "$guest_work")"
ci="$(ci_root)"

# The two scripts of the guest. The target is the second one's argument, so that
# row_limit.sh can put the row's hung target in its place.
{
  while IFS= read -r key; do
    var="ROW_$(printf '%s' "$key" | tr 'a-z-' 'A-Z_')"
    if [ -n "${!var+set}" ]; then printf 'export %s=%q\n' "$var" "${!var}"; fi
  done < <(awk -F'\t' '/^[ \t]*(#|$)/ { next } { sub(/^\+/, "", $1); print $1 }' "$ci/tool/row_keys.txt")
  printf 'cd %s || exit 1\n' "$guest_work_q"
  printf 'export IOS_SIMULATOR_SCALE=%q\n' "${IOS_SIMULATOR_SCALE:-1}"
  printf 'exec bash /Users/runner/ci/actions/capabilities/macos-vm/guest_macos_setup.sh\n'
} > "$vm/$run-setup.sh"
{
  printf 'cd %s || exit 1\n' "$guest_work_q"
  printf 'export CI_TOOL_ROOT=/Users/runner/ci CI=true GITHUB_ACTIONS=true\n'
  printf 'export IOS_SIMULATOR_SCALE=%q\n' "${IOS_SIMULATOR_SCALE:-1}"
  printf '. /Users/runner/setup/env.sh || exit 1\n'
  if [ "$guest_phone" = true ]; then
    printf 'export GUEST_PHONE=true INPUTS_ACCEL=none SNAP_FLAG=-no-snapshot'
    printf ' INPUTS_API_LEVEL=%q INPUTS_IMAGE=%q' "${ROW_API_LEVEL:-30}" "${ROW_ANDROID_EMULATOR_IMAGE:-}"
    printf ' INPUTS_FIREFOX_ANDROID=%q INPUTS_RECONCILE=%q' "${ROW_ANDROID_EMULATOR_FIREFOX:-false}" "${ROW_ANDROID_EMULATOR_RECONCILE:-true}"
    printf ' INPUTS_REPORT_JSON=%q ROW_MAKE=%q ROW_TIMEOUT=%q\n' "${ROW_REPORT_JSON:-test-results/int-android.json}" "$target" "${ROW_TIMEOUT:-}"
  fi
  printf 'words=('
  # printf with no word would print an empty one, which make refuses.
  if [ "${#words[@]}" -gt 0 ]; then printf ' %q' "${words[@]}"; fi
  printf ' )\n'
  if [ "${ROW_IOS_SIMULATOR:-false}" = true ]; then
    printf 'under=(bash /Users/runner/ci/actions/capabilities/ios-simulator/launch_watchdog.sh)\n'
  else
    printf 'under=()\n'
  fi
  cat <<'GUEST'
if [ -n "${DART:-}" ]; then
  echo "::group::flutter doctor -v"
  fvm flutter doctor -v || true
  echo "::endgroup::"
fi
code=0
if [ -n "${ANDROID_SERIAL:-}" ]; then bash "$CI_TOOL_ROOT/actions/capabilities/macos-vm/guest_phone.sh" || code=1; fi
if [ "${GUEST_PHONE:-false}" = true ]; then
  # emulator.sh boots the phone in this machine and runs the target as its command. The
  # row's limit on the host stands above the one it holds, which counts from here.
  command="make $1"
  for word in ${words[@]+"${words[@]}"}; do command="$command $(printf '%q' "$word")"; done
  printf 'export SETUP_START_CLOCK=%s\n' "$(perl -MTime::HiRes=time -e 'printf "%.3f", time')" > /Users/runner/phone-env.sh
  bash "$CI_TOOL_ROOT/actions/capabilities/android-emulator/adb_start.sh" || code=1
  if [ "$code" -eq 0 ]; then
    INPUTS_ENV_FILE=/Users/runner/phone-env.sh bash "$CI_TOOL_ROOT/actions/capabilities/android-emulator/emulator.sh" run "$command" || code=$?
  fi
elif [ "$code" -eq 0 ]; then ${under[@]+"${under[@]}"} make "$1" ${words[@]+"${words[@]}"} || code=$?; fi
if [ "$code" -ne 0 ] && ! ls -d /Applications/Xcode*.app > /dev/null 2>&1; then
  echo "::error::macos-vm: this image has no Xcode, only the Command Line Tools; a target that calls xcodebuild fails for that reason" >&2
fi
GUEST
  printf 'printf "%%s\\n" "$code" > /Users/runner/%s.exit\nexit "$code"\n' "$run"
} > "$vm/$run.sh"

# copy_in <folder> <guest folder, quoted>: the guest's folder holds these files alone.
# .dart_tool stays behind: it names the host's paths, and pub writes it anew.
copy_in() {
  tar -C "$1" --exclude=.dart_tool -cf - . | vm_ssh "rm -rf $2 && mkdir -p $2 && tar -C $2 -xf -"
}
send_scripts() {
  tar -C "$vm" -cf - "$run.sh" "$run-setup.sh" | vm_ssh "tar -C /Users/runner -xf -"
}
bounded "$MACOS_VM_COPY_LIMIT" copy_in "$ci" /Users/runner/ci || vm_fail "the ci tree could not be copied into the virtual machine"
if [ -z "${ROW_SOURCE_COMMIT:-}" ]; then
  bounded "$MACOS_VM_COPY_LIMIT" copy_in "$work" "$guest_work_q" || vm_fail "the workspace could not be copied into the virtual machine"
else
  # The strangers' road: the machine fetches the tree itself, so the runner never holds it.
  fetch="$(printf 'ROW_UNREAD=%q bash /Users/runner/ci/actions/capabilities/macos-vm/guest_fetch.sh %q %q %q %q' \
    "${ROW_UNREAD:-drop}" "$ROW_SOURCE_REPOSITORY" "$ROW_SOURCE_COMMIT" "$guest_work" "${ROW_SOURCE_FOLDER:-.}")"
  read -r -a prepare_words <<< "${ROW_SOURCE_PREPARE:-}"
  for word in ${prepare_words[@]+"${prepare_words[@]}"}; do fetch="$fetch $(printf '%q' "$word")"; done
  vm_ssh_command
  BOUNDED_GROUP=1 bounded "$MACOS_VM_COPY_LIMIT" bash "$here/../../../tool/ci/guest_output.sh" "${VM_SSH[@]}" "$fetch" ||
    vm_fail "the virtual machine could not fetch $ROW_SOURCE_REPOSITORY at $ROW_SOURCE_COMMIT"
fi
bounded "$MACOS_VM_TRY_LIMIT" send_scripts || vm_fail "the row's scripts could not be copied into the virtual machine"

if [ "$phone" = true ] || [ "$guest_phone" = true ]; then
  manager="$(find "$ANDROID_HOME/cmdline-tools" -path '*/bin/sdkmanager' -type f | sort | tail -n 1)"
  [ -n "$manager" ] || vm_fail "the host's Android SDK in $ANDROID_HOME has no command line tools to give the guest"
  bounded "$MACOS_VM_COPY_LIMIT" copy_in "${manager%/bin/sdkmanager}" /Users/runner/android-sdk/cmdline-tools/latest ||
    vm_fail "the Android command line tools could not be copied into the virtual machine"
fi
if [ "$phone" = true ]; then
  send_key() {
    tar -C "$HOME/.android" -cf - adbkey adbkey.pub | vm_ssh "mkdir -p ~/.android && tar -C ~/.android -xf - && chmod 600 ~/.android/adbkey"
  }
  bounded "$MACOS_VM_TRY_LIMIT" send_key || vm_fail "the phone's adb key could not be copied into the virtual machine"
fi

# The setup boots the simulator in one connection, and the target uses it in the next.
if [ "${ROW_IOS_SIMULATOR:-false}" = true ]; then vm_hold; fi
vm_ssh_command
# The setup runs what the package names (its SDK, its hooks), so its output is the guest's.
if ! BOUNDED_GROUP=1 bounded "$MACOS_VM_SETUP_LIMIT" bash "$here/../../../tool/ci/guest_output.sh" "${VM_SSH[@]}" "bash -l /Users/runner/$run-setup.sh"; then
  vm_shot setup || true
  vm_report
  vm_fail "what the row's keys ask for could not be set up in the virtual machine; the lines above say which"
fi

if [ "$phone" != true ]; then
  MACOS_VM_DIR="$vm" INPUTS_ENV_FILE="$env_file" exec bash "$here/run_target_in_macos_vm.sh" "$run" "$guest_work" "$target"
fi

# The phone lives while this one command runs: emulator.sh boots it, proves it, holds the
# row's time limit around the command and judges the reports, as on a hosted Mac. A command
# ended at its limit had no time to bring its results.
status=0
command="$(printf 'MACOS_VM_LIMITED=true MACOS_VM_DIR=%q bash %q %q %q' "$vm" "$here/run_target_in_macos_vm.sh" "$run" "$guest_work") \"$target\""
SNAP_FLAG=-no-snapshot INPUTS_FIREFOX_ANDROID="${ROW_ANDROID_EMULATOR_FIREFOX:-false}" \
  INPUTS_RECONCILE="${ROW_ANDROID_EMULATOR_RECONCILE:-true}" INPUTS_REPORT_JSON="${ROW_REPORT_JSON:-test-results/int-android.json}" \
  ROW_MAKE="$target" INPUTS_ENV_FILE="$env_file" bash "$android/emulator.sh" run "$command" || status=$?
if [ "$status" -eq 124 ]; then
  MACOS_VM_DIR="$vm" bash "$here/run_target_in_macos_vm.sh" --results "$guest_work" || true
fi
exit "$status"
