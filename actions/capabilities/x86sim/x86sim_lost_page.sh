#!/usr/bin/env bash
# Names a lost page on x86Sim where the phone logs its lines without their texts.
#
# lost_page.sh of ios-simulator reads Safari's log to say what happened to a page, and a
# crash report where the log has no texts. On x86Sim iOS 27 keeps the texts. iOS 26 does
# not: every line reads `<compose failure [shared UUID]>`, since its shared cache is built
# on the runner and logd gets no format strings of it, and x86Sim writes no crash report.
# What x86Sim does keep is launchd's own log of the device, with one line for each process
# that a signal ended: its time, its pid and the signal.
#
# boot_x86sim.sh names this script to check_lost_page.sh (LOST_PAGE_REPORT). It runs
# lost_page.sh as the check would. When the texts are missing, it first writes those lines
# of the page processes where lost_page.sh looks for crash reports, each as a file named
# x86sim-launchd-record that says it is no report of a Mac. It writes them for a browser
# in whose time no network process was ended, which the check asks about apart. With the
# texts there, nothing is written and lost_page.sh runs as it is. Launchd does not say
# which page process was in front, so a process that Safari ended itself while its browser
# was open would be named too.
#
# In the environment:
#   XCRUN_X86SIM_UDID  the id of the row's phone
#   X86SIM_CACHE       x86Sim's cache, which holds the phone's files
#   INPUTS_ENV_FILE    the env file lost_page.sh reads, for IOS_SIMULATOR_EVIDENCE
#
# Overrides for the offline test (x86sim_lost_page_test.sh):
#   X86SIM_LOST_PAGE   the script that names the cause (default lost_page.sh of ios-simulator)
#   X86SIM_AS_ROOT     the command that reads the phone's files as root; set and empty runs
#                      it as the caller (default sudo)
#
# Usage: x86sim_lost_page.sh <a mode of lost_page.sh> [...]
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/x86sim_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
export BOUNDED_SUBJECT=x86sim

udid="${XCRUN_X86SIM_UDID:?x86sim: XCRUN_X86SIM_UDID names no device}"
cache="${X86SIM_CACHE:?x86sim: X86SIM_CACHE names no folder}"
report="${X86SIM_LOST_PAGE:-$here/../ios-simulator/lost_page.sh}"
as_root="$(as_root X86SIM)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

texts_missing() {
  bounded "$X86SIM_COMMAND_LIMIT" xcrun simctl spawn "$udid" log show --last 5m --style compact \
    --predicate 'process == "MobileSafari"' > "$work/log" 2> /dev/null || return 1
  grep -F '<compose failure' "$work/log" > /dev/null
}

# records: writes the files into $work/records; fails when launchd's log cannot be read.
records() {
  local folder=""
  if [ -f "${INPUTS_ENV_FILE:-}" ]; then
    # Read in a shell of its own, which keeps the row's other values out of this one.
    folder="$(bash -c '. "$1"; printf %s "${IOS_SIMULATOR_EVIDENCE:-}"' _ "$INPUTS_ENV_FILE")"
  fi
  [ -n "$folder" ] || return 1
  mkdir -p "$work/records"
  $as_root find "$cache" -type f -ipath "*/com.apple.CoreSimulator.SimDevice.$udid/launchd.log" -exec cat {} + > "$work/launchd" || return 1
  [ -s "$work/launchd" ] || return 1
  python3 -I - "$work/launchd" "$work/records" "$folder" <<'EOF'
import glob, os, re, sys, time

log, out, folder = sys.argv[1:4]
line_form = re.compile(
    r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)(\.\d+) \(pid/\d+/com\.apple\.WebKit\.(WebContent|Networking)[^ ]* "
    r"\[(\d+)\]\) <\w+>: exited due to (SIG\w+)")
ends = []
with open(log, encoding="utf-8", errors="replace") as source:
    for line in source:
        found = line_form.match(line)
        if found:
            # launchd writes the phone's local time, which is the runner's own.
            local = time.strptime(found[1], "%Y-%m-%d %H:%M:%S")
            ends.append((time.mktime(local) + float(found[2]), found[3], found[4], found[5], line.strip()))

for close in glob.glob(os.path.join(folder, "ios-simulator-close-*.txt")):
    marks = {}
    with open(close, encoding="utf-8", errors="replace") as source:
        for line in source:
            words = line.split()
            if len(words) > 1 and words[0] in ("opening", "closing"):
                marks[words[0]] = float(words[1])
    if "opening" not in marks:
        continue
    within = [e for e in ends if marks["opening"] <= e[0] <= marks.get("closing", float("inf"))]
    if any(e[1] == "Networking" for e in within):
        continue
    for at, _, pid, signal, line in within:
        stamp = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(at)) + ("%.6f" % (at % 1))[1:]
        name = "com.apple.WebKit.WebContent-x86sim-launchd-record-%s.ips" % pid
        with open(os.path.join(out, name), "w", encoding="utf-8") as record:
            record.write(
                "x86Sim's record, not a crash report of a Mac: %s\n"
                "{\n"
                '  "source" : "x86Sim: launchd\'s line of the device",\n'
                '  "procRole" : "Foreground",\n'
                '  "pid" : %s,\n'
                '  "signal" : "%s",\n'
                '  "captureTime" : "%s %s"\n'
                "}\n" % (line, pid, signal, stamp, time.strftime("%z", time.localtime(at))))
EOF
}

status=0
if [ "${1:-}" = report ] && texts_missing && records; then
  IOS_SIMULATOR_REPORTS="$work/records" bash "$report" "$@" || status=$?
  echo "x86sim: this iOS logs its lines without their texts; each crash report above is x86Sim's own record of a signal, not a report of a Mac"
else
  bash "$report" "$@" || status=$?
fi
exit "$status"  # passes: the status of lost_page.sh
