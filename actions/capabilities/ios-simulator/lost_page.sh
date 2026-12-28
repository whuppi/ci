#!/usr/bin/env bash
# Says how the page of a failed row was lost on its iOS simulator, and keeps what proves it.
#
# A test program that loses its page says "Connection closed before test suite
# loaded", and one whose page never came says "Timed out waiting for Safari": neither
# says why. tool/phone_browser.sh leaves a file for each browser the row opened
# (ios-simulator-close-<number>.txt), and this script reads Safari's own log lines
# in the time between the opening and the close of each. It names one case for each
# browser, the first that happened to the row's page:
#
#   page process gone      Safari says that the page's process terminated, and why
#   network process gone   Safari says that its network process closed
#   page reloaded or left  a second load of the page's main frame
#   Safari gone            no MobileSafari among the processes just before the close
#   never opened           no open command worked; ios-simulator-open.log says why
#   opened, never loaded   Safari has no main frame that loaded
#   not decided            none of these: Safari and the page lived on. A connection that
#                          dropped looks like this, and so does a row that failed for
#                          another reason
#
# Safari loads pages of its own beside the row's (its start page, icons). The row's
# is the first main frame a Safari loads after it was opened: seen on iOS 27.2 in
# each way to lose a page. Safari loads a page again by itself when its process has
# gone, so only the first thing that happened counts.
#
#   lost_page.sh arm              names the folder of the evidence to the row, which
#                                 tool/phone_browser.sh and the modes below read. It is a
#                                 step of the capability's setup
#   lost_page.sh save <seconds>   writes ios-simulator-lost.txt in that time, and prints its
#                                 first line. actions/row-run calls it when the row reached
#                                 its limit, before the simulators are shut down
#   lost_page.sh report           prints that file, and writes it first when nothing
#                                 has: within IOS_SIMULATOR_LOST_LIMIT, and never in the last
#                                 IOS_SIMULATOR_KEPT_LIMIT seconds of the job. actions/row
#                                 calls it when the row has failed
#   lost_page.sh cost             prints the seconds the evidence of each closed browser
#                                 took, which is all that a row that passed pays
#
# save, report and cost exit 0 whatever they find: the row is red already. Every call to
# the phone and to the Mac's log ends at a limit, and a part that did not answer is said.
#
# Env: INPUTS_ENV_FILE, the row's env file, which holds IOS_SIMULATOR_UDID,
# IOS_SIMULATOR_EVIDENCE and setup's start clock; ROW_JOB_TIMEOUT, the job's limit in
# minutes, else ROW_TIMEOUT, the row's.
#
# Override for the offline test (lost_page_test.sh); its default is what a runner uses:
#   IOS_SIMULATOR_REPORTS   the folder of the Mac's crash reports
: "${IOS_SIMULATOR_LOST_LIMIT:=180}"   # seconds the evidence may take in all
: "${IOS_SIMULATOR_KEPT_LIMIT:=120}"   # seconds of the job kept for its uploads and post steps
: "${IOS_SIMULATOR_LOG_LIMIT:=90}"     # seconds one reading of a log may take, slow on a busy Mac
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/ios_simulator_limits.sh"
source "$here/../../../tool/ci/capability_lib.sh"
source "$here/mac_load.sh"
export BOUNDED_SUBJECT=ios-simulator

mode="${1:-}"
case "$mode" in
  arm)
    write_result evidence "${GITHUB_WORKSPACE:-$PWD}/test-results"
    exit 0  # passes: the folder is named, which is all this mode does
    ;;
  save | report | cost) ;;
  *) echo "usage: lost_page.sh arm | save <seconds> | report | cost" >&2; exit 2 ;;
esac

# What the row's target saw, out of its env file, read by a shell of its own.
udid="" folder="" began=""
if [ -f "${INPUTS_ENV_FILE:-}" ]; then
  row="$(bash -c '. "$1"; printf "%s\n" "${IOS_SIMULATOR_UDID:-}" "${IOS_SIMULATOR_EVIDENCE:-}" "${SETUP_START_CLOCK:-}"' _ "$INPUTS_ENV_FILE")"
  # A value the file does not hold leaves an empty line, and the last ones none.
  { read -r udid && read -r folder && read -r began; } <<< "$row" || true
fi
if [ -z "$udid" ] || [ -z "$folder" ]; then
  echo "ios-simulator: the row has no booted simulator, so nothing is said of a lost page"
  exit 0  # passes: a row whose setup failed before the simulator was ready
fi
told="$folder/ios-simulator-lost.txt"

if [ "$mode" = cost ]; then
  { cat "$folder"/ios-simulator-close-*.txt 2>/dev/null || true; } | awk '
    $1 == "took" { all = all (n++ ? ", " : "") $2 }
    END { if (n) print "ios-simulator: the evidence of " n " closed browsers took " all " seconds" }'
  exit 0  # passes: a line for the log, and nothing when no browser was closed
fi

if [ "$mode" = report ] && [ -s "$told" ]; then
  cat "$told"
  exit 0  # passes: the row's limit saved the evidence, and it is printed
fi

seconds="${2:-$IOS_SIMULATOR_LOST_LIMIT}"
minutes="${ROW_JOB_TIMEOUT:-${ROW_TIMEOUT:-}}"
if [ "$mode" = report ] && [ -n "$minutes" ] && [ -n "$began" ]; then
  seconds="$(awk -v s="$seconds" -v m="$minutes" -v b="$began" -v n="$(clock_at)" -v k="$IOS_SIMULATOR_KEPT_LIMIT" \
    'BEGIN { left = b + m * 60 - n - k; printf "%.3f\n", (left < s ? left : s) }')"
fi
if ! awk -v s="$seconds" 'BEGIN { exit !(s > 0) }'; then
  echo "ios-simulator: the job has no time left to say how its page was lost"
  exit 0  # passes: the job's last steps matter more than this one
fi
end="$(clock_at "$seconds")"

mkdir -p "$folder"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

# ask <file> <limit> <command...>: what the command printed, in the file, within that
# limit and the time that is left of the whole.
ask() {
  local file="$1" most="$2"
  shift 2
  ask_within "$(awk -v l="$most" -v r="$(clock_left "$end")" 'BEGIN { print (l < r ? l : r) }')" "$file" "$@"
}

# A command that failed or did not end is said in the file in one line.
ask_within() {
  local limit="$1" file="$2" status=0
  shift 2
  bounded "$limit" "$@" > "$file" 2> "$work/err" || status=$?
  if [ "$status" = 124 ]; then
    echo "(no answer in $limit seconds)" >> "$file"
  elif [ "$status" != 0 ]; then
    echo "(exit $status: $(tr '\n' ' ' < "$work/err" | cut -c1-300))" >> "$file"
  fi
}

group() {  # title file
  echo "::group::$1"
  if [ -s "$2" ]; then cat "$2"; else echo "(nothing)"; fi
  echo "::endgroup::"
}

# at <clock> [<format>]: the clock as local time, the way `log show` writes it.
at() { perl -MPOSIX=strftime -e 'print strftime($ARGV[1], localtime $ARGV[0]), "\n"' "$1" "${2:-%Y-%m-%d %H:%M:%S}"; }

# The browsers of the row, one a line: number, when it was asked for, had the page and
# was closed (`-` for what did not happen), and whether Safari was among the processes just
# before the close: yes, no, or - when they were not read.
browsers() {
  local file number
  for file in "$folder"/ios-simulator-close-*.txt; do
    [ -f "$file" ] || continue  # passes: a pattern that matched no file, and the caller says that no browser was opened
    number="${file##*-close-}"
    awk -v n="${number%.txt}" '
      BEGIN { opening = opened = closing = "-"; safari = "-"; seen = "no" }
      $1 == "opening" { opening = $2 }
      $1 == "opened"  { opened = $2 }
      $1 == "closing" { closing = $2 }
      /MobileSafari$/ { seen = "yes" }
      /load average/  { safari = seen }
      END { print n, opening, opened, closing, safari }' "$file"
  done | sort -n
}

# judge <opened> <closing> <from> <to> <safari>: the case of one browser, read from the
# lines of $work/safari between the two local times.
judge() {
  if [ "$1" = - ]; then
    echo "never opened"
    return 0  # passes: the browser has its case
  fi
  awk -v from="$3" -v to="$4" -v safari="$5" '
    { at = $1 " " substr($2, 1, 8) }
    at < from || at > to { next }
    !match($0, /MobileSafari\[[0-9]+/) { next }
    { pid = substr($0, RSTART + 13, RLENGTH - 13) }
    # A Safari that was closed with the browser before still logs its last lines.
    /::did(StartProvisional|Commit)LoadForFrame.*isMainFrame ?= ?1/ {
      page = ""
      if (match($0, /pageProxyID ?= ?[0-9]+/)) { page = pid "/" substr($0, RSTART, RLENGTH) }
      if (own == "" && /StartProvisional/) { own = page; next }
      if (page != own || failed) next
      if (/Commit/) { loaded = 1; next }
      if (what == "") what = "page reloaded or left, at " substr($2, 1, 8)
      next
    }
    # Safari shows a page of its own in the place of one whose load failed.
    /::didFailProvisionalLoadForFrame/ {
      if (own != "" && !loaded && !failed && match($0, /pageProxyID ?= ?[0-9]+/) && pid "/" substr($0, RSTART, RLENGTH) == own)
        failed = "the load failed, at " substr($2, 1, 8)
      next
    }
    /::dispatchProcessDidTerminate/ {
      if (!match($0, /pageProxyID ?= ?[0-9]+/) || pid "/" substr($0, RSTART, RLENGTH) != own || what != "") next
      why = match($0, /reason ?= ?[A-Za-z]+/) ? substr($0, RSTART, RLENGTH) : "no reason"
      sub(/reason ?= ?/, "reason ", why)
      process = match($0, /PID ?= ?[0-9]+/) ? substr($0, RSTART, RLENGTH) : "PID=?"
      sub(/PID ?= ?/, "", process)
      what = "page process gone, " why ", process " process ", at " substr($2, 1, 8)
      next
    }
    /NetworkProcessProxy::didClose/ {
      if (own != "" && index(own, pid "/") == 1 && what == "") what = "network process gone, at " substr($2, 1, 8)
    }
    END {
      if (what == "" && safari == "no") what = "Safari gone"
      if (what == "" && !loaded) what = "opened, never loaded" (failed ? ": " failed : "")
      print (what == "" ? "not decided" : what)
    }' "$work/safari"
}

evidence() {
  local list count number opening opened closing safari since to case first="" shown pid file reports newer
  list="$(browsers)"
  if [ -z "$list" ]; then
    echo "ios-simulator: the row opened no page in the simulator's browser, so none was lost"
    mac_load
    return 0  # passes: a row that tests an app, or that failed before its first page
  fi
  count="$(grep -c . <<< "$list")"
  since="$(awk 'NR == 1 || $2 < s { s = $2 } END { print s }' <<< "$list")"

  ask "$work/safari" "$IOS_SIMULATOR_LOG_LIMIT" xcrun simctl spawn "$udid" log show --start "$(at "$since")" --style compact --predicate \
    'process == "MobileSafari" AND subsystem == "com.apple.WebKit" AND (eventMessage CONTAINS "LoadForFrame" OR eventMessage CONTAINS "WebProcessProxy::didFinishLaunching" OR eventMessage CONTAINS "ProcessDidTerminate" OR eventMessage CONTAINS "processDidTerminate" OR eventMessage CONTAINS "Proxy::didClose" OR eventMessage CONTAINS "NetworkProcessProxy::didFinishLaunching" OR eventMessage CONTAINS "WebPageProxy::reload")'

  : > "$work/cases"
  while read -r number opening opened closing safari; do
    # A browser that was never closed was open until now, the end of the log.
    if [ "$closing" = - ]; then to=9999; else to="$(at "$closing")"; fi
    if grep -E '^\((no answer|exit)' "$work/safari" > /dev/null && [ "$opened" != - ] && [ "$safari" != no ]; then
      case="not decided: Safari's log could not be read"
    else
      case="$(judge "$opened" "$closing" "$(at "$opening")" "$to" "$safari")"
    fi
    shown="browser $number (opened $(at "$opening" | cut -c12-), $([ "$closing" = - ] && echo "never closed" || echo "closed $(at "$closing" | cut -c12-)")): $case"
    echo "$shown" >> "$work/cases"
    case "$case" in
      "not decided"*) ;;
      *) [ -n "$first" ] || first="$shown" ;;
    esac
  done <<< "$list"
  echo "ios-simulator: ${first:-not decided: Safari and the page of each of the $count browsers lived on until the close}"
  group "each browser of the row" "$work/cases"
  group "what Safari says of its pages and processes" "$work/safari"

  for pid in $(sed -n 's/^.*page process gone.* process \([0-9][0-9]*\),.*$/\1/p' "$work/cases" | sort -u); do
    ask "$work/phone" "$IOS_SIMULATOR_LOG_LIMIT" xcrun simctl spawn "$udid" log show --start "$(at "$since")" --style compact --predicate \
      "eventMessage CONTAINS \"$pid\" AND (process == \"runningboardd\" OR process == \"launchd_sim\" OR process == \"SpringBoard\")"
    tail -n 120 "$work/phone" > "$work/tail"
    group "what the phone says of the page process $pid" "$work/tail"
    ask "$work/mac" "$IOS_SIMULATOR_LOG_LIMIT" log show --start "$(at "$since")" --style compact --predicate \
      "eventMessage CONTAINS \"$pid\" AND (process == \"kernel\" OR process == \"ReportCrash\" OR process == \"osanalyticshelper\" OR process == \"launchd_sim\")"
    tail -n 120 "$work/mac" > "$work/tail"
    group "what this Mac says of the page process $pid" "$work/tail"
  done

  # macOS keeps 25 reports of one program and then writes no more.
  reports="${IOS_SIMULATOR_REPORTS:-$HOME/Library/Logs/DiagnosticReports}"
  newer="$work/since"
  touch -t "$(at "$since" %Y%m%d%H%M.%S)" "$newer"
  find "$reports" -maxdepth 1 -type f \( -name 'com.apple.WebKit.*' -o -name 'MobileSafari*' \) -newer "$newer" 2>/dev/null | sort > "$work/reports" || true
  echo "ios-simulator: $(grep -c . "$work/reports" || true) new crash reports of Safari and its processes"
  while IFS= read -r file; do
    group "the crash report ${file##*/}" "$file"
  done < "$work/reports"
  if [ "$(find "$reports" -maxdepth 1 -type f -name 'com.apple.WebKit.WebContent*' 2>/dev/null | grep -c . || true)" -ge 25 ]; then
    echo "ios-simulator: the folder of the crash reports holds 25 of the page process, and macOS writes no more of them"
  fi

  if [ -f "$folder/ios-simulator-open.log" ]; then group "the open commands that failed" "$folder/ios-simulator-open.log"; fi
  while read -r number _; do
    group "browser $number, just before it was closed" "$folder/ios-simulator-close-$number.txt"
  done <<< "$list"
  mac_load
}

begun="$(clock_at)"
# At the row's limit the phone still shows what it showed when the target was ended.
if [ "$mode" = save ]; then
  ask "$work/shot" "$IOS_SIMULATOR_COMMAND_LIMIT" xcrun simctl io "$udid" screenshot "$folder/ios-simulator-limit.png"
fi
evidence > "$work/told" 2>&1 || echo "ios-simulator: the evidence ended early" >> "$work/told"
echo "ios-simulator: this took $(awk -v b="$begun" -v n="$(clock_at)" 'BEGIN { printf "%.1f", n - b }') seconds" >> "$work/told"
cp "$work/told" "$told"
if [ "$mode" = save ]; then sed -n 1p "$told"; else cat "$told"; fi
exit 0  # passes: the row is red already, and this only says why
