#!/usr/bin/env bash
# Runs the script run_row_in_macos_vm.sh put into the guest, with the make target as its
# argument, judges how it ended, and copies the guest's test-results folder back.
#
# It is a script of its own because a row with an Android phone runs it as the command of
# the android-emulator capability, which holds the phone on the host while it runs.
#
# The guest runs the package's code: its output is printed between stop-commands
# (tool/ci/guest_output.sh), and its results are read through before they are placed
# (tool/ci/take_results.sh).
#
# The guest writes the target's exit code to a file of this run, and a pass needs both:
# ssh ended with 0, and the file says 0. A connection lost in the middle, a guest that
# died, or a file that is missing or says something else is red. The results come back
# also when the target failed or was ended at the row's limit.
#
# Input by environment:
#   MACOS_VM_DIR       the state folder of the machine (required)
#   MACOS_VM_LIMITED   `true` when the caller holds the row's time limit already; else the
#                      target runs under actions/row-run/row_limit.sh, which reads
#                      ROW_TIMEOUT, INPUTS_ENV_FILE and ROW_HUNG
#
# Usage: run_target_in_macos_vm.sh <run> <workspace in the guest> <make target>
#        run_target_in_macos_vm.sh --results <workspace in the guest>
#          copies the results back and does nothing else
# The target is the last word, where the limit puts the row's hung target in its place.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "${MACOS_VM_DIR:?run_target_in_macos_vm.sh: MACOS_VM_DIR is not set}" && pwd)"
# shellcheck source=/dev/null
if [ -f "$vm/limits.sh" ]; then source "$vm/limits.sh"; fi
: "${MACOS_VM_RESULTS_LIMIT:=60}"    # seconds the copy of test-results back may take
source "$here/macos_vm_lib.sh"
work="$(pwd)"
run="${1:?usage: run_target_in_macos_vm.sh <run> <workspace in the guest> <make target>}"
guest_work_q="$(printf '%q' "${2:?no workspace of the guest is given}")"

status=0
if [ "$run" != --results ]; then
  target="${3:?no make target is given}"
  vm_ssh_command
  # The guest runs the package's code, so no line of it is a workflow command.
  command=(bash "$here/../../../tool/ci/guest_output.sh" "${VM_SSH[@]}" "bash -l /Users/runner/$run.sh $target")
  if [ "${MACOS_VM_LIMITED:-false}" = true ]; then
    "${command[@]}" < /dev/null || status=$?
  else
    ROW_MAKE="$target" bash "$here/../../row-run/row_limit.sh" "${command[@]}" || status=$?
  fi
  if [ "$status" -ne 124 ]; then
    said="$(bounded_out "$MACOS_VM_TRY_LIMIT" vm_ssh "cat /Users/runner/$run.exit" 2>/dev/null)" || said=""
    if [ "$said" != "$status" ]; then
      # The guest wrote it, so only digits of it are printed.
      case "$said" in *[!0-9]*) said="something that is no number" ;; esac
      echo "::error::macos-vm: ssh ended with $status, and the guest wrote ${said:-no exit code}: the connection was lost or the target did not end, so the row is red" >&2
      vm_shot row || true
      vm_report
      status=1
    fi
  fi
fi

# 0: there are results, 1: there are none, anything else: the guest could not say.
looked=0
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh "test -d $guest_work_q/test-results" || looked=$?
copied=0
copy_back() {
  # The archive is the guest's, so it is read through before anything is written.
  vm_ssh "COPYFILE_DISABLE=1 tar -C $guest_work_q/test-results -cf - ." | bash "$here/../../../tool/ci/take_results.sh" "$work"
}
if [ "$looked" -eq 0 ]; then
  bounded "$MACOS_VM_RESULTS_LIMIT" copy_back || copied=1
elif [ "$looked" -ne 1 ]; then
  copied=1
fi
if [ "$copied" -ne 0 ]; then
  echo "::error::macos-vm: could not copy test-results/ back from the virtual machine" >&2
  [ "$status" -ne 0 ] || status=1
fi
exit "$status"
