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
# launch watchdog. Last, the guest's test-results folder comes back, also when the
# target failed or was ended at its limit.
#
# The guest writes the target's exit code to a file of this run, and a pass needs both:
# ssh ended with 0, and the file says 0. A connection lost in the middle, a guest that
# died, or a file that is missing or says something else is red.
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
: "${MACOS_VM_RESULTS_LIMIT:=60}"    # seconds the copy of test-results back may take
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
${under[@]+"${under[@]}"} make "$1" ${words[@]+"${words[@]}"} || code=$?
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
bounded "$MACOS_VM_COPY_LIMIT" copy_in "$work" "$guest_work_q" || vm_fail "the workspace could not be copied into the virtual machine"
bounded "$MACOS_VM_COPY_LIMIT" copy_in "$ci" /Users/runner/ci || vm_fail "the ci tree could not be copied into the virtual machine"
bounded "$MACOS_VM_TRY_LIMIT" send_scripts || vm_fail "the row's scripts could not be copied into the virtual machine"

if ! bounded "$MACOS_VM_SETUP_LIMIT" vm_ssh "bash -l /Users/runner/$run-setup.sh"; then
  vm_shot setup || true
  vm_report
  vm_fail "what the row's keys ask for could not be set up in the virtual machine; the lines above say which"
fi

vm_ssh_command
status=0
ROW_MAKE="$target" INPUTS_ENV_FILE="$env_file" bash "$here/../../row-run/row_limit.sh" \
  "${VM_SSH[@]}" "bash -l /Users/runner/$run.sh $target" || status=$?

if [ "$status" -ne 124 ]; then
  said="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh "cat /Users/runner/$run.exit" 2>/dev/null)" || said=""
  if [ "$said" != "$status" ]; then
    echo "::error::macos-vm: ssh ended with $status, and the guest wrote ${said:-no exit code}: the connection was lost or the target did not end, so the row is red" >&2
    vm_shot row || true
    vm_report
    status=1
  fi
fi

# 0: there are results, 1: there are none, anything else: the guest could not say.
looked=0
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh "test -d $guest_work_q/test-results" || looked=$?
copied=0
copy_back() {
  vm_ssh "COPYFILE_DISABLE=1 tar -C $guest_work_q/test-results -cf - ." | tar -C "$work/test-results" -xf -
}
if [ "$looked" -eq 0 ]; then
  mkdir -p "$work/test-results"
  bounded "$MACOS_VM_RESULTS_LIMIT" copy_back || copied=1
elif [ "$looked" -ne 1 ]; then
  copied=1
fi
if [ "$copied" -ne 0 ]; then
  echo "::error::macos-vm: could not copy test-results/ back from the virtual machine" >&2
  [ "$status" -ne 0 ] || status=1
fi
exit "$status"
