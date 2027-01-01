#!/usr/bin/env bash
# Tests: tool/ci/check_lost_page.sh
# Offline: xcrun plays Safari with curl, ps names a process of this test as the page's,
# and a stub names the cause. Covers: both processes are ended, each with its signal, and
# a cause that fits passes, with a crash report or without; a cause that does not fit
# fails; a process that ended by itself is passed over; a page that never loads, a phone with no such process and no simulator fail by name.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
cleanup() {
  [ ! -f "$dir/pids" ] || while read -r p; do kill -KILL "$p" 2>/dev/null || true; done < "$dir/pids"  # passes: cleanup, with no process file when nothing was started
  rm -rf "$dir"
}
trap cleanup EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/xcrun" <<'STUB'
#!/usr/bin/env bash
case "$*" in
  "simctl openurl"*)
    [ -z "${NO_PAGE:-}" ] || exit 0
    curl -fsS --max-time 10 "$4" > /dev/null
    curl -fsS --max-time 10 "${4}loaded" > /dev/null ;;
esac
STUB
# ps starts the process it names, so that there is one to end, and writes down how it ended.
cat > "$dir/ps" <<'STUB'
#!/usr/bin/env bash
case "$*" in *etime*) exit 0 ;; esac
if [ -n "${GONE:-}" ]; then  # a process that ends between the list and the kill
  true & wait $!
  echo "$! /Library/Developer/CoreSimulator/com.apple.WebKit.WebContent"
  [ "$GONE" != all ] || exit 0
fi
for name in WebContent Networking; do
  perl -e '$SIG{SEGV} = sub { open F, ">>", $ARGV[0]; print F "SEGV\n"; exit }; sleep 30' "$DIR/ended" > /dev/null 2>&1 &
  echo $! >> "$DIR/pids"
  sleep 0.3
  echo "$! /Library/Developer/CoreSimulator/com.apple.WebKit.$name"
done
echo "1 /System/Library/com.apple.WebKit.WebContent"
STUB
cat > "$dir/report" <<'STUB'
#!/usr/bin/env bash
. "$INPUTS_ENV_FILE"
[ "$1" = report ] && [ "$IOS_SIMULATOR_UDID" = UDID-1 ] && [ -s "$IOS_SIMULATOR_EVIDENCE/ios-simulator-close-1.txt" ] || exit 1
echo x >> "$DIR/asked"
# As lost_page.sh does, the first answer is kept in the evidence folder and said again.
told="$IOS_SIMULATOR_EVIDENCE/ios-simulator-lost.txt"
if [ -s "$told" ]; then cat "$told"; exit 0; fi
# The first LATE asks find no crash report yet; the next names the page's end, then the network's.
n="$(grep -c x "$DIR/asked")"
{
  if [ "$n" -le "${LATE:-0}" ]; then echo "$UNREAD"
  elif [ "$n" -eq "$((${LATE:-0} + 1))" ]; then echo "$FIRST"
  else echo "$SECOND"; fi
} | tee "$told"
STUB
chmod +x "$dir/xcrun" "$dir/ps" "$dir/report"

page="ios-simulator: browser 1 (opened 1, closed 2): page process gone, reason Crash"
network="ios-simulator: browser 1 (opened 1, closed 2): network process gone, at 3"
# run <expected exit> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  rm -f "$dir/asked" "$dir/ended"
  env DIR="$dir" PHONE_XCRUN="$dir/xcrun" LOST_PAGE_PS="$dir/ps" LOST_PAGE_REPORT="$dir/report" IOS_SIMULATOR_UDID=UDID-1 \
    LOST_PAGE_SEEN_PAUSE=0.3 LOST_PAGE_OPEN_PAUSE=0.1 FIRST="$page" SECOND="$network" "$@" \
    bash "$here/check_lost_page.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want"; }
}
says() { grep -F -- "$1" "$dir/out" > /dev/null || { cat "$dir/out" >&2; fail "the output lacks: $1"; }; }

run 0
says "com.apple.WebKit.WebContent was ended with SEGV, and the row says: browser 1 (opened 1, closed 2): page process gone, reason Crash"
says "com.apple.WebKit.Networking was ended with KILL, and the row says: browser 1 (opened 1, closed 2): network process gone, at 3"
says "no crash report was found"
says "the evidence at the close took"
[ "$(cat "$dir/ended")" = SEGV ] || fail "the page's process did not get a SEGV: $(cat "$dir/ended")"
run 0 FIRST="$page
::group::the crash report x.ips"
says "a crash report was found and printed"
run 0 LOST_PAGE_SIGNAL=KILL
[ ! -e "$dir/ended" ] || fail "LOST_PAGE_SIGNAL did not name the signal"
ok "a page and a network process are lost, each cause fits, and a crash report is told and not asked for"

run 1 FIRST="ios-simulator: not decided: Safari lived on"
says "::error::lost-page: com.apple.WebKit.WebContent was ended with SEGV, and the cause is not 'page process gone'"
run 1 SECOND="$page"
says "the cause is not 'network process gone'"
ok "a cause that does not fit fails, naming both"

# A killed network process leaves no crash report, so where the log has no texts the row
# cannot say it: that is the answer asked for there. A page process leaves one.
unread="ios-simulator: browser 1 (opened 1, closed 2): not decided: Safari's log cannot be read on this Mac (its texts are missing)"
run 0 SECOND="$unread"
says "com.apple.WebKit.Networking was ended with KILL, and nothing on this Mac can say it: browser 1 (opened 1, closed 2): not decided: Safari's log cannot be read"
run 1 LATE=100000 UNREAD="$unread" LOST_PAGE_REPORT_LIMIT=1 LOST_PAGE_REPORT_PAUSE=0.1
says "::error::lost-page: com.apple.WebKit.WebContent was ended with SEGV, and the cause is not 'page process gone' (exit 0): $unread"
[ "$(grep -c x "$dir/asked")" -gt 1 ] || fail "the cause was asked only once"
ok "a crash report that never comes is red with the same words, after the limit"
run 0 LATE=2 UNREAD="$unread" LOST_PAGE_REPORT_PAUSE=0.1
says "com.apple.WebKit.WebContent was ended with SEGV, and the row says: browser 1 (opened 1, closed 2): page process gone, reason Crash"
[ "$(grep -c x "$dir/asked")" = 4 ] || fail "asked $(grep -c x "$dir/asked") times, expected 4: three for the page and one for the network"
ok "a crash report that comes late is waited for, asked for anew each time"
run 1 SECOND="ios-simulator: browser 1 (opened 1, closed 2): not decided: Safari's log is empty"
says "the cause is not 'network process gone'"
ok "a network process that ended passes undecided where the log's texts are missing, and nowhere else"

run 0 GONE=one
[ "$(cat "$dir/ended")" = SEGV ] || fail "the process that still ran was not ended"
run 1 GONE=all
says "every com.apple.WebKit.WebContent had ended by itself"
ok "a spare process that ended by itself is passed over, and a page needs one that was ended here"

run 1 NO_PAGE=1 LOST_PAGE_OPEN_LIMIT=0.5
says "the page to lose did not load"
printf '#!/usr/bin/env bash\nexit 0\n' > "$dir/none"
chmod +x "$dir/none"
run 1 LOST_PAGE_PS="$dir/none"
says "no com.apple.WebKit.WebContent runs on the phone"
run 1 IOS_SIMULATOR_UDID=
says "IOS_SIMULATOR_UDID names no simulator"
printf '#!/usr/bin/env bash\ncase "$*" in *terminate*) sleep 30 ;; *openurl*) curl -fsS --max-time 10 "${4}loaded" > /dev/null ;; esac\n' > "$dir/stuck"
chmod +x "$dir/stuck"
run 1 PHONE_XCRUN="$dir/stuck" LOST_PAGE_CLOSE_LIMIT=1
says "the browser was not closed"
ok "a page that never loads, a phone with no such process, no simulator and a browser that stays open fail by name"

echo "check_lost_page_test: all cases pass"
