#!/usr/bin/env bash
# Makes the user `runner` in a freshly started arm64 system, through the user `admin`
# that Cirrus Labs' images have, switches off what costs time and no package calls
# (guest_quiet.sh), and installs the Command Line Tools when the system lacks them.
#
# It runs after every boot, since the system is used as it was pulled. The guest's host
# key is read by ssh-keyscan from 127.0.0.1, where only this machine's qemu listens; from
# then on every connection checks it. The caller, boot_macos_vm.sh, reports a failure and
# ends the machine.
#
# Usage: add_user_arm64.sh <state folder>
: "${MACOS_VM_ARM64_TOOLS_LIMIT:=14400}"   # seconds the Command Line Tools may take in the emulator
: "${MACOS_VM_RESTART_LIMIT:=420}"   # seconds a guest that closed ssh may take to answer from a new start; a first start took up to 275 s to answer
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
vm="$(cd "${1:?usage: add_user_arm64.sh <state folder>}" && pwd)"
source "$here/macos_vm_lib.sh"

began=$SECONDS
deadline="$(clock_at "$MACOS_VM_LOGIN_LIMIT")"
while :; do
  vm_alive || vm_fail "the virtual machine ended before ssh answered"
  # A guest that does not answer yet gives no key, which is not yet a fault.
  ssh-keyscan -T "$MACOS_VM_TRY_LIMIT" -t ed25519 -p "$(cat "$vm/port")" 127.0.0.1 2>/dev/null |
    awk '$2 == "ssh-ed25519" { print $2 " " $3 }' > "$vm/hostkey" || true
  if [ -s "$vm/hostkey" ]; then break; fi
  if clock_past "$(clock_at)" "$deadline"; then vm_fail "ssh did not answer within $MACOS_VM_LOGIN_LIMIT seconds"; fi
  sleep "$MACOS_VM_LOGIN_PAUSE"
done
echo "macos-vm: ssh answered after $((SECONDS - began)) s"
vm_known_host "$vm/hostkey"

export VM_LOGIN="admin"
vm_wait_login || vm_fail "the user admin of the pulled system cannot log in"
make_user() {
  vm_ssh_password 'cat > /tmp/user.sh && echo admin | sudo -S sh /tmp/user.sh' < "$here/guest_arm64_user.sh"
}
session() { vm_ssh_password 'sysctl -n kern.bootsessionuuid'; }
before="$(bounded_out "$MACOS_VM_TRY_LIMIT" session)" || before=""
made=0
bounded "$MACOS_VM_LOGIN_LIMIT" make_user || made=$?
# 255 is ssh's own status: the guest closed the connection under the script, as a macOS
# that restarts on its first start does. Such a guest can still answer on its way down, so
# it is waited for until it answers from another start, then asked why, and the user made
# once more: the script may run again. Any other failure is final.
if [ "$made" = 255 ]; then
  echo "::warning::macos-vm: the connection was lost while the user runner was made; waiting for the guest to start again"
  deadline="$(clock_at "$MACOS_VM_RESTART_LIMIT")"
  restarted=false
  while vm_alive; do
    now="$(bounded_out "$MACOS_VM_TRY_LIMIT" session 2> /dev/null)" || now=""
    if [ -n "$before" ] && [ -n "$now" ] && [ "$now" != "$before" ]; then restarted=true; break; fi
    if clock_past "$(clock_at)" "$deadline"; then break; fi
    sleep "$(clock_nap "$MACOS_VM_LOGIN_PAUSE" "$deadline")"
  done
  if [ "$restarted" = true ]; then
    echo "macos-vm: the guest started again"
  else
    echo "::warning::macos-vm: no restart was seen in $MACOS_VM_RESTART_LIMIT seconds; the user is made again all the same"
    vm_wait_login || vm_fail "the guest did not answer again after the connection was lost"
  fi
  why() {
    vm_ssh_password 'sysctl -n kern.boottime; last -6 reboot shutdown
      log show --last 5m --style compact --predicate "process == \"shutdown\" OR process == \"reboot\" OR eventMessage CONTAINS[c] \"system shutdown\"" 2> /dev/null | tail -n 20'
  }
  bounded "$MACOS_VM_TRY_LIMIT" why || echo "macos-vm: the guest did not say why"
  made=0
  bounded "$MACOS_VM_LOGIN_LIMIT" make_user || made=$?
fi
[ "$made" = 0 ] || vm_fail "the user runner could not be made"

export VM_LOGIN="runner"
bounded "$MACOS_VM_TRY_LIMIT" vm_ssh_password 'sudo -n true && test -O ~ && test -w ~' ||
  vm_fail "the user runner cannot log in, has no sudo, or has a home that is not its own"
quiet() {
  vm_ssh_password 'bash -s' < "$here/guest_quiet.sh"
}
bounded "$MACOS_VM_LOGIN_LIMIT" quiet || echo "::warning::macos-vm: not everything a row never needs could be switched off, so the machine stays busy for longer" >&2
tools() {
  vm_ssh_password 'bash -s' < "$here/guest_tools.sh"
}
bounded "$MACOS_VM_ARM64_TOOLS_LIMIT" tools || vm_fail "the Command Line Tools were not installed"
echo "macos-vm: the user is ready after $((SECONDS - began)) s"
