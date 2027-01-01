#!/usr/bin/env bash
# Proves check_chrome_page.sh offline: the page server is the real one on this machine's own
# address, and Chrome is a stub that reads the redirect file it is given and asks for what
# the page's script would. Covers: a page whose script runs passes, with package:test's
# flags, and the browser is ended; a Chrome that loads nothing, and one that ends first,
# are red with the first and last lines of its log; macOS with no CHROME_EXECUTABLE is red.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" > /dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" > /dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

cat > "$dir/chrome" <<'STUB'
#!/usr/bin/env bash
echo "$*" > "$STUB_DIR/args"
echo "$$" > "$STUB_DIR/pid"
for word; do case "$word" in *redirect.html) redirect="$word" ;; esac; done
for n in $(seq 1 60); do echo "log line $n"; done
case "${STUB:-load}" in
  load)
    url="$(sed -n 's/.*location = "\(.*\)".*/\1/p' "$redirect")"
    python3 -c 'import sys, urllib.request; urllib.request.urlopen(sys.argv[1] + "loaded").read()' "$url" ;;
  crash) exit 139 ;;
esac
sleep 60
STUB
chmod +x "$dir/chrome"

# run <expected exit> [VAR=value...]
run() {
  local want="$1" got=0
  shift
  rm -f "$dir/args" "$dir/pid"
  env STUB_DIR="$dir" CHROME_SYSTEM=linux CHROME_EXECUTABLE="$dir/chrome" CHROME_PAGE_PAUSE=0.2 "$@" \
    bash "$here/check_chrome_page.sh" > "$dir/out" 2>&1 || got=$?
  [ "$got" = "$want" ] || { cat "$dir/out" >&2; fail "exit $got, expected $want, for: $*"; }
}

run 0 CHROME_PAGE_LIMIT=60
has "$dir/out" "the page's script ran after"
for flag in --headless --disable-gpu --disable-dev-shm-usage --enable-logging=stderr --user-data-dir=; do has "$dir/args" "$flag"; done
has "$dir/args" "redirect.html"
hasnt "$dir/args" "--no-sandbox"
hasnt "$dir/args" "--dump-dom"
sleep 0.3
if kill -0 "$(cat "$dir/pid")" 2>/dev/null; then fail "the browser still runs"; fi
ok "a page whose script runs passes, started as package:test starts Chrome, and the browser is ended"
run 1 STUB=silent CHROME_PAGE_LIMIT=2
has "$dir/out" "the page's script did not run in 2 seconds"
has "$dir/out" "log line 1"
has "$dir/out" "log line 60"
sleep 0.3
if kill -0 "$(cat "$dir/pid")" 2>/dev/null; then fail "the silent browser still runs"; fi
ok "a Chrome that loads nothing is red at the limit, with the first and last lines of its log"
run 1 STUB=crash CHROME_PAGE_LIMIT=60
has "$dir/out" "Chrome ended with exit 139 before the page's script ran"
has "$dir/out" "log line 1"
ok "a Chrome that ends before the script ran is red with its exit code"
run 1 CHROME_SYSTEM=macos CHROME_EXECUTABLE=
has "$dir/out" "CHROME_EXECUTABLE is not set"
ok "macOS with no CHROME_EXECUTABLE is red with what to do"
echo "check_chrome_page_test: all cases pass"
