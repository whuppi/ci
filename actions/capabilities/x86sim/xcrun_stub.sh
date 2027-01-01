#!/usr/bin/env bash
# Answers the `xcrun simctl` calls that our scripts make of a booted phone, by x86Sim.
#
# boot_x86sim.sh puts a program named xcrun on the row's PATH that runs this script, so
# tool/phone_browser.sh and the ios-simulator capability's scripts run unchanged. It
# answers exactly these, and refuses any other call with exit 64 and a line naming it:
#   openurl, terminate, io <device> screenshot <file>, spawn, getenv, get_app_container,
#   bootstatus [-b], list devices [booted] [-j], list runtimes [-j]
# A <device> is the row's phone by its id, by its name or `booted`.
#
# In the environment:
#   XCRUN_X86SIM_BIN    the x86sim command
#   XCRUN_X86SIM_PHONE  the name x86Sim has for the row's phone
#   XCRUN_X86SIM_UDID   its id, which the row knows it by
#
# Usage: xcrun_stub.sh simctl <call> [...]
set -euo pipefail

call="$*"
x86sim="${XCRUN_X86SIM_BIN:?xcrun: XCRUN_X86SIM_BIN names no x86sim}"
phone="${XCRUN_X86SIM_PHONE:?xcrun: XCRUN_X86SIM_PHONE names no phone}"
udid="${XCRUN_X86SIM_UDID:?xcrun: XCRUN_X86SIM_UDID names no device}"

refuse() {
  echo "xcrun (x86sim): no such call here: $call" >&2
  exit 64
}

# device <word>: refuses any device but the row's own, which is the one x86Sim has.
device() {
  case "$1" in
    "$udid" | "$phone" | booted) ;;
    *)
      echo "xcrun (x86sim): no such device: $1" >&2
      exit 1
      ;;
  esac
}

[ "${1:-}" = simctl ] && [ $# -ge 2 ] || refuse
verb="$2"
shift 2

case "$verb" in
  openurl) [ $# = 2 ] || refuse; device "$1"; exec "$x86sim" --phone "$phone" openurl "$2" ;;
  terminate) [ $# = 2 ] || refuse; device "$1"; exec "$x86sim" --phone "$phone" terminate "$2" ;;
  io) [ $# = 3 ] && [ "$2" = screenshot ] || refuse; device "$1"; exec "$x86sim" --phone "$phone" screenshot "$3" ;;
  spawn) [ $# -ge 2 ] || refuse; device "$1"; shift; exec "$x86sim" --phone "$phone" spawn "$@" ;;
  getenv) [ $# = 2 ] || refuse; device "$1"; exec "$x86sim" getenv "$phone" "$2" ;;
  get_app_container)
    [ $# -ge 2 ] || refuse
    device "$1"
    shift
    exec "$x86sim" --phone "$phone" get_app_container "$@"
    ;;
  bootstatus) [ $# -ge 1 ] || refuse; device "$1"; exec "$x86sim" --phone "$phone" wait home 600 ;;
  list)
    kind="${1:-}"
    json=""
    booted=""
    shift || refuse
    for word in "$@"; do
      case "$word" in
        -j | --json) json=-j ;;
        booted) booted=yes ;;
        *) refuse ;;
      esac
    done
    case "$kind" in
      devices | runtimes) ;;
      *) refuse ;;
    esac
    # x86Sim's own xcrun lists in Apple's shape, and lists every device whatever is asked.
    if [ -n "$booted" ] && [ -n "$json" ]; then
      "$x86sim" tool xcrun simctl list "$kind" -j | jq '.devices |= map_values(map(select(.state == "Booted")))'
    else
      exec "$x86sim" tool xcrun simctl list "$kind" ${json:+"$json"}
    fi
    ;;
  *) refuse ;;
esac
