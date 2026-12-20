#!/usr/bin/env bash
# Names the device that futureware-tech/simulator-action booted, for the
# ios-simulator capability's empty `runtime`. action.yml runs this script after
# that action's step, which gives the device's id in its `udid` output and boots
# the device without waiting for it. The device is then the only booted
# simulator, which is the one Flutter picks.
#
# SIMULATOR_UDID is that output. The script waits until the device is ready
# (simctl bootstatus -b, as the runtime path waits in action.yml), then writes
# the id as `udid`, and as IOS_SIMULATOR_UDID to the row's env file, the way
# install_runtime.sh does. It sets no DEVELOPER_DIR: this path uses the image's
# default Xcode.
#
# Result: when RESULT_FILE names a file, it gets udid=<id>.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"

udid="${SIMULATOR_UDID:-}"
if [ -z "$udid" ]; then
  echo "::error::ios-simulator: futureware-tech/simulator-action gave no udid, so the device it booted cannot be named" >&2
  exit 1
fi

xcrun simctl bootstatus "$udid" -b
write_result udid "$udid"
