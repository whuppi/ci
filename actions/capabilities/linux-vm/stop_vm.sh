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
if kill "$pid" 2>/dev/null; then
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill -9 "$pid" 2>/dev/null || true
  echo "linux-vm: stopped"
else
  echo "linux-vm: the machine was already gone"
fi
rm -f "$pidfile"
