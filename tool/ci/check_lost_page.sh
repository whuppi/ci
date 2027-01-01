#!/usr/bin/env bash
# Loses a page on the booted iPhone simulator on purpose, twice, and checks that its cause is named.
#
# A part of the phone browser check on an iPhone: check_phone_browser.sh runs it after
# its suite. It opens a page of this machine through tool/phone_browser.sh, as a test
# program does, ends the page's process, closes the browser and asks lost_page.sh (of
# the ios-simulator capability) what happened. Then once more with Safari's network
# process. It fails when the cause is not the one it brought about. Where this Mac's log
# tool lacks the texts of Safari's lines (lost_page.sh says when), only a crash report can
# name a cause, and a killed network process leaves none: "not decided" for that reason
# is then the answer asked for.
#
# The page's process is ended with SEGV, the signal of a crash. Whether that leaves a
# crash report depends on the machine, so the check says which it was and does not ask
# for one. On a developer's Mac a crash may open a window: LOST_PAGE_SIGNAL=KILL there.
#
# Env:
#   IOS_SIMULATOR_UDID  the booted simulator
#   LOST_PAGE_SIGNAL    the signal that ends the page's process (default SEGV)
#
# Overrides for the offline test (check_lost_page_test.sh); each default is what a machine uses:
#   LOST_PAGE_PS        the program that lists the processes (default ps)
#   LOST_PAGE_REPORT    the script that names the cause (default lost_page.sh of ios-simulator)
#
# Usage: check_lost_page.sh
: "${LOST_PAGE_OPEN_LIMIT:=300}"    # seconds a page may take to load
: "${LOST_PAGE_OPEN_PAUSE:=0.5}"    # seconds between looks for it
: "${LOST_PAGE_SEEN_PAUSE:=5}"      # seconds Safari gets to notice that a process has gone
: "${LOST_PAGE_CLOSE_LIMIT:=130}"   # seconds phone_browser.sh may take to end: its evidence and its close
: "${LOST_PAGE_CLOSE_PAUSE:=0.2}"   # seconds between looks for its end
: "${LOST_PAGE_REPORT_LIMIT:=60}"   # seconds a page process's crash report may take to be there, where nothing else can name its end
: "${LOST_PAGE_REPORT_PAUSE:=5}"    # seconds between two asks for it
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
source "$here/wait_lib.sh"
export BOUNDED_SUBJECT=lost-page

udid="${IOS_SIMULATOR_UDID:-}"
[ -n "$udid" ] || { echo "::error::lost-page: IOS_SIMULATOR_UDID names no simulator" >&2; exit 1; }
work="$(mktemp -d)"
opener="" server=""
clean() {
  local p
  for p in $opener $server; do kill "$p" 2>/dev/null || true; done
  rm -rf "${work:?}"
}
trap clean EXIT

die() {
  echo "::error::lost-page: $*" >&2
  exit 1
}

served() { [ -s "$work/port" ]; }
loaded() {
  cut -f1 "$work/requests" | grep -Fx /loaded > /dev/null && return 0  # passes: a probe answers yes: the page ran
  kill -0 "$opener" 2>/dev/null || return 2
  return 1
}
closed() { ! kill -0 "$opener" 2>/dev/null; }

# The answer of lost_page.sh where the Mac's log tool lacks the texts and no crash report is there.
no_texts="): not decided: Safari's log cannot be read on this Mac (its texts are missing)"

# ask_cause: what lost_page.sh says happened, in `said`, its exit in `status`. It keeps its
# first answer in a file of the evidence folder, which is removed, so that it looks anew.
ask_cause() {
  rm -f "$work/results/ios-simulator-lost.txt"
  status=0
  INPUTS_ENV_FILE="$work/env.sh" bash "${LOST_PAGE_REPORT:-$here/../../actions/capabilities/ios-simulator/lost_page.sh}" report > "$work/said" 2>&1 || status=$?
  said="$(sed -n 1p "$work/said")"
}

# lose <program> <signal> <cause>: opens a page, ends the program, and asks for the cause.
lose() {
  local program="$1" signal="$2" cause="$3" pids pid ended said status=0 deadline
  : > "$work/requests"
  rm -rf "${work:?}/port" "${work:?}/results"
  python3 "$here/page_server.py" "$work/requests" "$work/port" > "$work/server.log" 2>&1 &
  server=$!
  WAIT_SUBJECT="lost-page: the server of the page" wait_until "$LOST_PAGE_OPEN_LIMIT" "$LOST_PAGE_OPEN_PAUSE" served || die "this machine served no page"
  PHONE_DEVICE="$udid" PHONE_EVIDENCE_DIR="$work/results" bash "$here/../phone_browser.sh" --phone=iphone-safari \
    "http://localhost:$(cat "$work/port")/" > "$work/opener.log" 2>&1 &
  opener=$!
  WAIT_SUBJECT="lost-page: the page" wait_until "$LOST_PAGE_OPEN_LIMIT" "$LOST_PAGE_OPEN_PAUSE" loaded ||
    { cat "$work/opener.log" >&2; die "the page to lose did not load"; }

  pids="$("${LOST_PAGE_PS:-ps}" -Ao pid,args | awk -v p="$program" '/CoreSimulator/ && index($0, p) { print $1 }')"
  [ -n "$pids" ] || die "no $program runs on the phone"
  # Safari keeps a second page process ready, and which one holds the page only its log says.
  # Safari also ends a spare one by itself, so one that is gone by now is passed over.
  ended=0
  for pid in $pids; do
    if kill -s "$signal" "$pid" 2>/dev/null; then
      ended=1
    elif kill -0 "$pid" 2>/dev/null; then
      die "$program ($pid) could not be ended"
    fi
  done
  [ "$ended" = 1 ] || die "every $program had ended by itself before it could be ended here"
  sleep "$LOST_PAGE_SEEN_PAUSE"
  kill "$opener" 2>/dev/null || true
  WAIT_SUBJECT="lost-page: the close of the browser" wait_until "$LOST_PAGE_CLOSE_LIMIT" "$LOST_PAGE_CLOSE_PAUSE" closed || die "the browser was not closed"
  wait "$opener" || true
  kill "$server" 2>/dev/null || true
  wait "$server" 2>/dev/null || true
  opener="" server=""

  printf 'export IOS_SIMULATOR_UDID=%q\nexport IOS_SIMULATOR_EVIDENCE=%q\n' "$udid" "$work/results" > "$work/env.sh"
  ask_cause
  # Where the log has no texts only a crash report names a page's end, and a slow Mac writes
  # that report some time after the process has ended. So the cause is asked again until the
  # report is there; a Mac that names it at once waits for nothing.
  if [ "$program" = com.apple.WebKit.WebContent ] && [[ "$said" == *"$no_texts"* ]]; then
    deadline="$(clock_at "$LOST_PAGE_REPORT_LIMIT")"
    while [[ "$said" == *"$no_texts"* ]] && ! clock_past "$(clock_at)" "$deadline"; do
      sleep "$(clock_nap "$LOST_PAGE_REPORT_PAUSE" "$deadline")"
      ask_cause
    done
  fi
  if [ "$status" = 0 ] && [ "$program" = com.apple.WebKit.Networking ] &&
     [[ "$said" == *"$no_texts"* ]]; then
    echo "lost-page: $program was ended with $signal, and nothing on this Mac can say it: ${said#ios-simulator: }"
    return 0  # passes: the log has no texts here and there is no crash report of a kill
  fi
  if [ "$status" != 0 ] || [[ "$said" != *"): $cause"* ]]; then
    cat "$work/said" >&2
    die "$program was ended with $signal, and the cause is not '$cause' (exit $status): $said"
  fi
  echo "lost-page: $program was ended with $signal, and the row says: ${said#ios-simulator: }"
  grep -E '^took ' "$work/results"/ios-simulator-close-1.txt | sed 's/^/lost-page: the evidence at the close /' || true
  if grep -F "::group::the crash report" "$work/said" > /dev/null; then
    echo "lost-page: a crash report was found and printed"
  else
    echo "lost-page: no crash report was found"
  fi
}

lose com.apple.WebKit.WebContent "${LOST_PAGE_SIGNAL:-SEGV}" "page process gone"
lose com.apple.WebKit.Networking KILL "network process gone"
