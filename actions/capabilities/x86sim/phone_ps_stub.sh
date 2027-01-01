#!/usr/bin/env bash
# Lists the phone's processes the way `ps` lists a simulator's on a Mac, by x86Sim.
#
# On a Mac the processes of a simulator are the Mac's own, and their paths lie under
# CoreSimulator: tool/phone_browser.sh finds Safari among them and tool/ci/check_lost_page.sh
# ends them by their pid. On x86Sim they run translated under Linux, where `ps` does not
# name them so. x86Sim knows which Linux process is which, so boot_x86sim.sh sets
# PHONE_PS and LOST_PAGE_PS to this. It answers `-Ao pid,args` and `-Ao pid,etime,args`,
# one line for each process of the phone: its Linux pid, which `kill` takes, its age, and
# /CoreSimulator followed by its program's path in the phone. Any other call is refused.
#
# In the environment: XCRUN_X86SIM_BIN, the x86sim command, and XCRUN_X86SIM_PHONE, the
# name x86Sim has for the row's phone.
#
# Usage: phone_ps_stub.sh -Ao pid[,etime],args
set -euo pipefail

x86sim="${XCRUN_X86SIM_BIN:?ps: XCRUN_X86SIM_BIN names no x86sim}"
phone="${XCRUN_X86SIM_PHONE:?ps: XCRUN_X86SIM_PHONE names no phone}"

case "$*" in
  "-Ao pid,args") age=false ;;
  "-Ao pid,etime,args") age=true ;;
  *)
    echo "ps (x86sim): no such call here: $*" >&2
    exit 64
    ;;
esac

listed="$("$x86sim" --phone "$phone" ps --json)"
jq -r --argjson age "$age" '
  def two: tostring | if length < 2 then "0" + . else . end;
  .processes[]
  | (.uptime_ms / 1000 | floor) as $s
  | (if $s >= 3600 then "\($s / 3600 | floor | two):" else "" end) as $hours
  | [(.host_pid | tostring),
     (if $age then "\($hours)\($s % 3600 / 60 | floor | two):\($s % 60 | two)" else empty end),
     "/CoreSimulator\(.path)"]
  | join(" ")' <<< "$listed"
