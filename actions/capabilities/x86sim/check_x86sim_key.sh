#!/usr/bin/env bash
# Refuses a row whose `x86sim` key cannot be served, before any capability runs.
#
# With `x86sim: true` the phone of the row's ios-simulator keys comes from x86Sim, which
# runs Apple's iOS simulator on Linux, and the ios-simulator capability does not run. So
# the key needs `ios-simulator: true`, a Linux X64 runner, and no virtual machine, and
# the row's `ios-simulator-runtime` must be one x86Sim boots (x86sim_runtimes.sh).
# Every refusal is made here, ahead of the downloads.
#
# Input by environment: ROW_X86SIM, ROW_IOS_SIMULATOR, ROW_IOS_SIMULATOR_RUNTIME,
# ROW_MACOS_VM, ROW_LINUX_VM, RUNNER_OS, RUNNER_ARCH.
#
# Usage: check_x86sim_key.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_runtimes.sh"

die() {
  echo "::error::x86sim: $*" >&2
  exit 1
}

case "${ROW_X86SIM:-}" in
  "" | false) exit 0 ;;  # passes: the row does not ask for x86Sim
  true) ;;
  *) die "the row's x86sim is true or false, got '$ROW_X86SIM'" ;;
esac

[ "${ROW_IOS_SIMULATOR:-}" = true ] || die "x86sim gives the phone of ios-simulator: true, and the row has no such key"
[ -z "${ROW_MACOS_VM:-}" ] || die "x86sim does not run beside macos-vm: a row has one phone"
[ -z "${ROW_LINUX_VM:-}" ] || die "x86sim does not run inside linux-vm: it runs on the runner itself"
if [ "${RUNNER_OS:-}" != Linux ] || [ "${RUNNER_ARCH:-}" != X64 ]; then
  die "x86sim runs on a Linux X64 runner only, this one is ${RUNNER_OS:-unknown} ${RUNNER_ARCH:-unknown}"
fi
version="$(x86sim_runtime "${ROW_IOS_SIMULATOR_RUNTIME:-}")" || exit 1
echo "x86sim: the row's phone is iOS $version on x86Sim, not Apple's simulator on a Mac"
