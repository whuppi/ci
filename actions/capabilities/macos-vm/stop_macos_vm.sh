#!/usr/bin/env bash
# Ends the virtual machine boot_macos_vm.sh started, by its pid file. No error when
# the machine is already gone or was never started.
#
# It first prints how little memory the host had left while the machine ran and how much
# of its swap was used (watch_memory.sh): a guest whose memory was in the swap stood still,
# which looks like a slow row. Then it prints the macOS and the Xcode the row ran in
# (boot_macos_vm.sh).
#
# Input by environment: MACOS_VM_DIR, the state folder (default
# $RUNNER_TEMP/macos-vm, else $TMPDIR/macos-vm, else /tmp/macos-vm).
#
# Usage: stop_macos_vm.sh
set -euo pipefail

pidfile="${MACOS_VM_DIR:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/macos-vm}/pid"

# First, also for a machine that is gone: nothing writes into the folder once this script ends.
bash "$(dirname "$0")/watch_memory.sh" --end "${pidfile%/pid}"

[ -f "$pidfile" ] || { echo "macos-vm: no machine to stop"; exit 0; }  # passes: no machine was started, so none is running
if [ -s "${pidfile%pid}memory" ]; then
  read -r least most < "${pidfile%pid}memory"
  echo "macos-vm: while the machine ran, the host had $least MiB free at the least and used $most MiB of its swap at the most"
fi
if [ -s "${pidfile%pid}system" ]; then
  echo "macos-vm: the row ran in $(cat "${pidfile%pid}system")"
fi
pid="$(cat "$pidfile")"
# qemu may run as another user (tool/ci/close_host.sh), whose process only root ends.
end() { kill "$@" 2>/dev/null || sudo -n kill "$@" 2>/dev/null; }
if end "$pid"; then
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    ps -p "$pid" > /dev/null 2>&1 || break
    sleep 1
  done
  end -9 "$pid" || true  # passes: it has ended already
  echo "macos-vm: stopped"
else
  echo "macos-vm: the machine was already gone"
fi
# What the machine's user tried to reach and was refused, its phone's emulator among it.
bash "$(dirname "$0")/../../../tool/ci/refused_ports.sh" macos-vm
held="${pidfile%pid}held"
if [ -f "$held" ]; then
  kill "$(cat "$held")" 2>/dev/null || true  # passes: the connection may have ended with the machine
fi
rm -f "$pidfile" "$held" "${pidfile%pid}memory" "${pidfile%pid}system"
