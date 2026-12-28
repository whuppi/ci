#!/usr/bin/env bash
# Writes the daemons of quiet_services.txt off in the store of a simulator that
# has not booted yet, so they never start. quiet_services.txt says why.
#
# A device's launchd (launchd_sim, a process of the Mac) reads its disable
# overrides from disabled.plist in /private/var/tmp/com.apple.CoreSimulator.SimDevice.<udid>
# when it starts, so what is written there before the first boot costs no simctl
# call a daemon. Apple documents neither the file nor its place, so
# wait_simulator.sh checks after the boot that it was read. install_runtime.sh
# runs this when it makes an iOS 27 device; a device that was there before keeps
# the store it has.
#
# Env:
#   IOS_SIMULATOR_SERVICES    the list of labels (default quiet_services.txt beside this script)
#   IOS_SIMULATOR_STORE_ROOT  folder of the devices' stores (default /private/var/tmp)
# Usage: quiet_simulator.sh <udid>
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"

die() {
  echo "::error::ios-simulator: $*" >&2
  exit 1
}

udid="${1:-}"
[ -n "$udid" ] || die "quiet_simulator.sh needs the device's udid"
list="${IOS_SIMULATOR_SERVICES:-$here/quiet_services.txt}"
store="${IOS_SIMULATOR_STORE_ROOT:-/private/var/tmp}/com.apple.CoreSimulator.SimDevice.$udid"

labels="$(awk '!/^#/ && NF { print $1 }' "$list")"
[ -n "$labels" ] || die "$list names no daemon"

mkdir -p "$store"
{
  echo '<?xml version="1.0" encoding="UTF-8"?>'
  echo '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">'
  echo '<plist version="1.0">'
  echo '<dict>'
  while IFS= read -r label; do
    printf '\t<key>%s</key>\n\t<true/>\n' "$label"
  done <<< "$labels"
  echo '</dict>'
  echo '</plist>'
} > "$store/disabled.plist"
echo "ios-simulator: $(wc -l <<< "$labels" | tr -d ' ') daemons written off in $store/disabled.plist"
