#!/usr/bin/env bash
# Tests: page_lib.sh page_server.py
# Proves prove_page offline, with the real server and the real phone_browser.sh.
# A stub stands in for xcrun; its open command plays the phone's browser with
# curl. Cases: a page that runs its script passes and the browser is closed; an
# open command that succeeds and loads nothing fails at the limit, as does a
# page that is fetched and never runs; a page that loads and gets no frames fails
# by name, and one with frames passes; a page that is stuck after its first open
# is opened again, each try twice as long as the one before; an open command that keeps failing is
# shown with what it said; a machine that cannot serve a page is named; a
# browser that does not close is ended at PAGE_CLOSE_LIMIT. No case leaves a
# process or a file behind.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/tmp" "$dir/nopython"

# A failure prints what the case said, below its reason, so that one that happens once can be read.
fail() {
  echo "FAIL: $1" >&2
  if [ -f "$dir/out" ]; then sed 's/^/  | /' "$dir/out" >&2; fi
  if [ -f "$dir/calls" ]; then sed 's/^/  call: /' "$dir/calls" >&2; fi
  exit 1
}
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then fail "$1 has: $2"; fi; }

# BROWSER: loads (asks for the page and what its script asks for, with the
# frames of FRAMES in its seconds), fetches (the
# page alone), nothing, stuck-once (nothing, then loads), refuses (the open command itself fails).
cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$2" in
  openurl)
    url="$4"
    case "$BROWSER" in
      refuses) echo "the device refused the address" >&2; exit 60 ;;
      nothing) exit 0 ;;
      stuck-once) [ "$(grep -c '^simctl openurl' "$CALLS")" -gt 1 ] || exit 0 ;;
    esac
    curl -fsS --max-time 10 -A "a phone" "$url" > "$PAGE_COPY"
    [ "$BROWSER" = fetches ] || curl -fsS --max-time 10 -A "a phone" "${url}loaded"
    [ "$BROWSER" != fetches ] || exit 0
    second=0
    for frames in ${FRAMES:-60 60 60 60 60}; do
      second=$((second + 1))
      curl -fsS --max-time 10 -A "a phone" "${url}frames/$second/$frames"
    done
    ;;
  terminate) if [ -n "${CLOSE_HANGS:-}" ]; then sleep 30; fi ;;
esac
STUB
chmod +x "$dir/bin/xcrun"
printf '#!/usr/bin/env bash\necho "no python here" >&2\nexit 1\n' > "$dir/nopython/python3"
chmod +x "$dir/nopython/python3"

cat > "$dir/caller.sh" <<'CALLER'
set -euo pipefail
source "$LIB"
report() { curl -fsS --max-time 10 -A "the report" "http://localhost:$1/from-the-report"; echo "report for port $1, browser closed: $(grep -c terminate "$CALLS" || true)"; }
prove_page iphone-safari "$LIMIT" 0.1 report
CALLER

# run <expected exit> <browser> <limit> [VAR=value...]
run() {
  local want="$1" browser="$2" limit="$3" status=0
  shift 3
  : > "$dir/calls"
  env LIB="$here/page_lib.sh" CALLS="$dir/calls" PAGE_COPY="$dir/page" TMPDIR="$dir/tmp" \
    PHONE_XCRUN="$dir/bin/xcrun" PHONE_DEVICE=DEVICE-1 PHONE_OPEN_PAUSE=0.1 PAGE_SUBJECT=a-phone \
    BROWSER="$browser" LIMIT="$limit" ${@+"$@"} bash "$dir/caller.sh" > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || fail "exit $status, expected $want, for a browser that $browser"
  [ -z "$(ls -A "$dir/tmp")" ] || fail "files were left behind: $(ls "$dir/tmp")"
  if pgrep -f "$dir/tmp" > /dev/null; then fail "a server was left running"; fi
}

run 0 loads 20
has "$dir/out" "a-phone: iphone-safari loaded and drew the page after"
has "$dir/out" ": a phone"
has "$dir/calls" "simctl terminate DEVICE-1 com.apple.mobilesafari"
hasnt "$dir/out" "report for port"
has "$dir/page" 'new Image().src = "/loaded"'
has "$dir/page" 'new Image().src = "/frames/"'
ok "a page that runs its script passes, and the browser is closed"

# The limit holds the start of the page's server and of the opener too, so a busy
# machine needs more than a moment of it.
run 1 nothing 5
has "$dir/out" "::error::a-phone: iphone-safari did not show a page of this machine in"
has "$dir/out" "(limit 5s): the browser never asked for the page"
has "$dir/out" "phone_browser: iphone-safari has the page"
grep -E '^report for port [0-9]+, browser closed: 0$' "$dir/out" > /dev/null || { fail "the report was not made with the port and the browser open"; }
has "$dir/calls" "simctl terminate DEVICE-1 com.apple.mobilesafari"
ok "an open command that succeeds and loads nothing fails at the limit, and the report comes while the browser is open"

# The first open answers that it worked and loads nothing; the second loads.
run 0 stuck-once 20 PAGE_TRY_LIMIT=0.3
has "$dir/out" "::warning::a-phone: iphone-safari opened a page of this machine and did not load it in 0.3s: the browser never asked for the page; opening it again"
grep -E '^report for port [0-9]+, browser closed: 0$' "$dir/out" > /dev/null || { fail "the stuck try has no report made while the browser was open"; }
grep -E '^a-phone: iphone-safari loaded and drew the page after [0-9]+s: a phone$' "$dir/out" > /dev/null || { fail "the browser that loaded the page is not named"; }
hasnt "$dir/out" "::error::"
printf 'openurl\nterminate\nopenurl\nterminate\n' > "$dir/want"
cut -d' ' -f2 "$dir/calls" | cmp -s - "$dir/want" || fail "the browser was not closed between two tries: $(cat "$dir/calls")"
ok "a page that was opened and never loads is reported, closed and opened again, and the proof passes"

run 1 nothing 6 PAGE_TRY_LIMIT=0.2
has "$dir/out" "did not load it in 0.2s"
has "$dir/out" "did not load it in 0.4s"
has "$dir/out" "::error::a-phone: iphone-safari did not show a page of this machine in"
ok "each try gets twice the time of the one before, and the limit ends them all"

run 1 fetches 5
has "$dir/out" "the browser asked for the page, and the page's script never ran"
ok "a page that is fetched and never runs fails, and the error says so"

# Loaded, and no frames: the limit and the try have time left, so it is the
# page's own limit that ends the wait, and the page is opened one time.
started=$SECONDS
run 1 loads 60 PAGE_DRAWN_LIMIT=2 FRAMES="4 0 0 0 0 0 0 0"
[ $((SECONDS - started)) -lt 40 ] || fail "a page with no frames was waited for past PAGE_DRAWN_LIMIT"
has "$dir/out" "::error::a-phone: iphone-safari did not show a page of this machine in"
has "$dir/out" "the page loaded and is not drawn; something covers it or the browser does not render it (frames in each second: 4 0 0 0 0 0 0 0)"
grep -E '^report for port [0-9]+, browser closed: 0$' "$dir/out" > /dev/null || { fail "a page that is not drawn has no report"; }
[ "$(grep -c '^simctl openurl' "$dir/calls")" = 1 ] || fail "a page that is not drawn was opened again: $(cat "$dir/calls")"
ok "a page that loads and gets no frames after the first four fails by name at PAGE_DRAWN_LIMIT, with the report"

run 1 loads 60 PAGE_DRAWN_LIMIT=2 FRAMES="60 60 60 0 0 0 0 0"
has "$dir/out" "the page loaded and is not drawn; something covers it or the browser does not render it (frames in each second: 60 60 60 0 0 0 0 0)"
ok "a page that is drawn for a few seconds and then covered fails by name too"

# The slowest page that was drawn on a phone, and one that starts late.
run 0 loads 60 FRAMES="11 28 29 28 39"
run 0 loads 60 FRAMES="0 0 3 12 10 11 9"
run 1 loads 60 PAGE_DRAWN_LIMIT=2 FRAMES="1 1 1 1 1 1 1 1"
ok "a slow page and one that starts late pass, and a frame a second is not a page that is drawn"

run 1 refuses 5
has "$dir/out" "the browser never asked for the page"
has "$dir/out" "the device refused the address"
has "$dir/out" "report for port"
ok "an open command that keeps failing is shown with what it said"

run 1 loads 20 PATH="$dir/nopython:$PATH"
has "$dir/out" "::error::a-phone: this machine could not serve a page: no python here"
[ ! -s "$dir/calls" ] || fail "a page was opened with no server: $(cat "$dir/calls")"
ok "a machine that cannot serve the page is named, and nothing is opened"

run 0 loads 20 CLOSE_HANGS=1 PAGE_CLOSE_LIMIT=0.5
has "$dir/out" "a-phone: closing the browser: 'page_opener_gone' did not succeed in 0.5 seconds"
ok "a browser that does not close is ended at PAGE_CLOSE_LIMIT, and the proof stands"

# A busy machine: phone_browser.sh is ended while its last step takes its file away.
mkdir -p "$dir/slow"
printf '#!/usr/bin/env bash\nsleep 1\nexec /bin/rm "$@"\n' > "$dir/slow/rm"
chmod +x "$dir/slow/rm"
run 0 loads 20 CLOSE_HANGS=1 PAGE_CLOSE_LIMIT=0.5 PATH="$dir/slow:$PATH"
ok "a phone_browser.sh that is ended before it has cleaned up leaves no file"

echo "page_lib_test: all cases pass"
