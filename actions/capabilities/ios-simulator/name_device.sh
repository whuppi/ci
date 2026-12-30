#!/usr/bin/env bash
# Boots the device of a row, waits until it is ready, and names it for the row.
#
# action.yml runs it after the step that gave the device: install_runtime.sh for a row
# with a `runtime`, else futureware-tech/simulator-action, which boots the device without
# waiting for it. boot_lib.sh says how it waits, and when a new device takes the place of
# one that failed to boot. So the device that is up is named here, after the boot: the
# id is written as `udid`, and as IOS_SIMULATOR_UDID to the row's env file. It is then the
# only booted simulator, which is the one Flutter picks.
#
# Env: SIMULATOR_UDID, the id of the device
#
# Result: when RESULT_FILE names a file, it gets udid=<id>.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/mac_load.sh"
source "$here/boot_lib.sh"
export BOUNDED_SUBJECT=ios-simulator

udid="${SIMULATOR_UDID:-}"
if [ -z "$udid" ]; then
  echo "::error::ios-simulator: the step before gave no udid, so there is no device to boot" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
booted_udid=""
boot_device "the row's device" "$udid" "$work"
write_result udid "$booted_udid"
