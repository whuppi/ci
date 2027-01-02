#!/usr/bin/env bash
# Ends the virtual machine boot_vm.sh started, by its pid file. No error when the
# machine is already gone or was never started.
#
# Input by environment: LINUX_VM_DIR, the state folder (default
# $RUNNER_TEMP/linux-vm, else $TMPDIR/linux-vm, else /tmp/linux-vm).
#
# Usage: stop_vm.sh
set -euo pipefail

dir="${LINUX_VM_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/linux-vm}"
pidfile="$dir/qemu.pid"

[ -f "$pidfile" ] || { echo "linux-vm: no machine to stop"; exit 0; }  # passes: no machine was started, so none is running
pid="$(cat "$pidfile")"
# qemu runs as another user (tool/ci/close_host.sh), whose process only root ends.
end() { kill "$@" 2>/dev/null || sudo -n kill "$@" 2>/dev/null; }
if end "$pid"; then
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    ps -p "$pid" > /dev/null 2>&1 || break
    sleep 1
  done
  end -9 "$pid" || true  # passes: it has ended already
  echo "linux-vm: stopped"
else
  echo "linux-vm: the machine was already gone"
fi
bash "$(dirname "$0")/../../../tool/ci/refused_ports.sh" linux-vm
rm -f "$pidfile"
