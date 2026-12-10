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
# Env: ROW_HEADLESS_DISPLAY ("true" puts xvfb-run first), INPUTS_LAUNCH_WATCHDOG
# (the launch-watchdog output of actions/setup; empty for no watchdog),
# ROW_MAKE (the target).
#
# Override for the offline test (direct_test.sh); its default is what a runner uses,
# so nothing changes when it is unset:
#   RUN_SCRIPT   the script compose.sh wrote (default /tmp/make-run.sh)
set -eo pipefail

cmd=()
[ "${ROW_HEADLESS_DISPLAY}" = "true" ] && cmd+=(xvfb-run)
[ -n "${INPUTS_LAUNCH_WATCHDOG:-}" ] && cmd+=(bash "$INPUTS_LAUNCH_WATCHDOG")
cmd+=("${RUN_SCRIPT:-/tmp/make-run.sh}" "${ROW_MAKE}")
"${cmd[@]}"
