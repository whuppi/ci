#!/usr/bin/env bash
# The make target of a row whose phone runs beside a virtual Mac, run in the Mac:
# from the phone's shell nothing of the runner and no address of the cloud opens.
# The phone is on the runner under the machine's own user (phone_user.sh), so its
# shell is held by the same rules as the machine. The control comes first and is
# waited for: a phone's network comes up some seconds after it is settled, and with
# no network "closed" proves nothing.
#
# Env: ANDROID_HOME, ANDROID_SERIAL (the row's phone), ANDROID_EMULATOR_NETWORK_LIMIT, seconds
# to wait for the control (default 120).
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/android_emulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/phone_user.sh"
export BOUNDED_SUBJECT=check_phone_walls
: "${ANDROID_EMULATOR_NETWORK_LIMIT:=120}" # the phone's network comes up about 11 s after it settles on a runner; ten times that

adb="${ANDROID_HOME:?}/platform-tools/adb"
serial="${ANDROID_SERIAL:?check_phone_walls: the row has no phone}"

phone() { bounded_out "$ANDROID_EMULATOR_ADB_LIMIT" "$adb" -s "$serial" shell "$1" 2>&1 | tr -d '\r'; }
# reach <host> <port>: nc's exit code in the phone, 0 when the connection opened.
reach() { phone "toybox nc -w 5 $1 $2 </dev/null >/dev/null 2>&1; echo \$?" | tail -1; }

began=$SECONDS
until [ "$(reach 1.1.1.1 443)" = 0 ]; do
  if [ $((SECONDS - began)) -ge "$ANDROID_EMULATOR_NETWORK_LIMIT" ]; then
    echo "::error::check_phone_walls: the phone opened no address outside in $ANDROID_EMULATOR_NETWORK_LIMIT s, so nothing below would prove anything; its addresses: $(phone 'ip -4 -o addr show' | awk '$2 != "lo" {print $2 "=" $4}' | tr '\n' ' ')" >&2
    exit 1
  fi
  sleep 5
done
echo "check_phone_walls: the phone has its network, $((SECONDS - began)) s after the row's start"

# The phone's own adb server opens at the same loopback (10.0.2.2), so "closed" below is the
# firewall's doing and not a way that is not there.
[ "$(reach 10.0.2.2 "$PHONE_ADB_PORT")" = 0 ] || {
  echo "::error::check_phone_walls: the phone does not open its own adb server at 10.0.2.2:$PHONE_ADB_PORT, so a closed port would prove nothing" >&2
  exit 1
}

open=""
# sshd and the emulator's console on the runner's loopback, and the cloud's metadata
# address: each opens from a phone that runs as the runner.
for target in "10.0.2.2 22" "10.0.2.2 5554" "169.254.169.254 80"; do
  read -r host port <<< "$target"
  code="$(reach "$host" "$port")"
  if [ "$code" = 0 ]; then open="$open $host:$port"; fi
  echo "check_phone_walls: $host:$port -> $code"
done
[ -z "$open" ] || { echo "::error::check_phone_walls: the phone's shell opens$open" >&2; exit 1; }
echo "check_phone_walls: nothing of the runner and no address of the cloud opens from the phone"
