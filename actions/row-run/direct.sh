#!/usr/bin/env bash
# Runs the composed run script directly: the make target, with the two things a
# row may put in front of it. The display prefix and, on an iOS row, the launch
# watchdog are the only variables, applied to doctor and make alike.
#
#   neither    <run script> <target>
#   headless   xvfb-run <run script> <target>
#   watchdog   bash <watchdog> <run script> <target>
#   both       xvfb-run bash <watchdog> <run script> <target>
#
# A row that asks for the display on a machine with no xvfb-run (macOS, Windows)
# fails with what to change, and nothing runs.
#
# Env: ROW_HEADLESS_DISPLAY ("true" puts xvfb-run first), INPUTS_LAUNCH_WATCHDOG
# (the launch-watchdog output of actions/row-setup; empty for no watchdog),
# ROW_MAKE (the target), and the row's time: ROW_TIMEOUT and INPUTS_ENV_FILE, read
# by row_limit.sh, which bounds the target to the time the row has left.
#
# Override for the offline test (direct_test.sh); its default is what a runner uses,
# so nothing changes when it is unset:
#   RUN_SCRIPT   the script compose.sh wrote (default /tmp/make-run.sh)
set -eo pipefail

cmd=()
if [ "${ROW_HEADLESS_DISPLAY}" = "true" ]; then
  if ! command -v xvfb-run > /dev/null 2>&1; then
    echo "::error::run: the row asks for headless-display and this machine has no xvfb-run; a virtual display exists on a Linux runner only, so take the key off this row" >&2
    exit 1
  fi
  cmd+=(xvfb-run)
fi
[ -n "${INPUTS_LAUNCH_WATCHDOG:-}" ] && cmd+=(bash "$INPUTS_LAUNCH_WATCHDOG")
cmd+=("${RUN_SCRIPT:-/tmp/make-run.sh}" "${ROW_MAKE}")

"$(dirname "$0")/row_limit.sh" "${cmd[@]}"
