#!/usr/bin/env bash
# Connects the guest's own adb server to the Android phone that runs on the Linux host,
# and proves that the phone answers.
#
# The emulator listens for adb on the host's 127.0.0.1:5555, which the guest reaches as
# 10.0.2.2:5555, qemu's name for the host. The guest has an adb server of its own, not the
# host's: a port that adb forwards for Flutter must open in the guest, where Flutter is.
# The host's adb key was copied here before, so the phone knows this server.
#
# Input by environment, from the row's env file: ANDROID_HOME and ANDROID_SERIAL, the
# phone's address.
#
# Usage: guest_phone.sh
: "${MACOS_VM_PHONE_LIMIT:=120}"    # seconds the phone may take to answer the guest
: "${MACOS_VM_PHONE_PAUSE:=3}"      # seconds between two tries
: "${MACOS_VM_ADB_LIMIT:=20}"       # seconds one adb call may take
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/../../../tool/ci/capability_lib.sh"
adb="${ANDROID_HOME:?guest_phone.sh: ANDROID_HOME is not set}/platform-tools/adb"
: "${ANDROID_SERIAL:?guest_phone.sh: ANDROID_SERIAL is not set}"

answers() {
  bounded "$MACOS_VM_ADB_LIMIT" "$adb" connect "$ANDROID_SERIAL" > /dev/null 2>&1 || return 1
  [ "$(bounded_out "$MACOS_VM_ADB_LIMIT" "$adb" get-state 2> /dev/null)" = device ] || return 1
}
if ! WAIT_SUBJECT=macos-vm wait_until "$MACOS_VM_PHONE_LIMIT" "$MACOS_VM_PHONE_PAUSE" answers; then
  echo "::error::macos-vm: the Android phone on the host does not answer the guest at $ANDROID_SERIAL; what adb lists:" >&2
  bounded "$MACOS_VM_ADB_LIMIT" "$adb" devices -l >&2 || true
  exit 1
fi
echo "macos-vm: the phone at $ANDROID_SERIAL runs Android $(bounded_out "$MACOS_VM_ADB_LIMIT" "$adb" shell getprop ro.build.version.release | tr -d '\r')"
