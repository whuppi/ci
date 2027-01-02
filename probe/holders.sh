#!/usr/bin/env bash
# Probe only, started in the background by the guest's row script once emulator.sh has
# returned: who still holds the pipe of the ssh session, after 60 and after 300 seconds.
# holders.sh <pid of the row script>
set -uo pipefail
# It reads every process of a machine: on a runner's only.
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "probe: refusing to run outside a GitHub runner (GITHUB_ACTIONS)" >&2; exit 1; }

pipe="$(lsof -a -p "$1" -d 1 -F d 2>/dev/null | sed -n 's/^d//p' | head -n 1)"
echo "probe: $(date -u +%H:%M:%S) the row script $1 writes to the pipe [$pipe]"
for wait in 60 240; do
  sleep "$wait"
  echo "probe: $(date -u +%H:%M:%S) processes of the machine's user:"
  ps -U "$(id -u)" -o pid,ppid,pgid,etime,command | cut -c1-200
  echo "probe: $(date -u +%H:%M:%S) open ends of that pipe:"
  # the other end of a pipe is named by the device this end points at
  lsof -n -P 2>/dev/null | grep -F -- "$pipe" | cut -c1-200
done
