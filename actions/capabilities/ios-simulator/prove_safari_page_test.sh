#!/usr/bin/env bash
# Tests: prove_safari_page.sh ios_simulator_limits.sh
# Proves prove_safari_page.sh offline: a stub stands in for xcrun, and its open
# command plays Safari with curl. Cases: a page that loads passes, on the device
# the environment names; a page that does not load fails at
# IOS_SIMULATOR_PAGE_LIMIT with the booted devices, a screenshot in
# test-results/ and the system log; a simulator that answers none of those still
# ends with the page's error; no device is refused before any call.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/bin" "$dir/work"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }
has() { grep -F -- "$2" "$1" >/dev/null || { cat "$1" >&2; fail "$1 lacks: $2"; }; }
hasnt() { if grep -F -- "$2" "$1" >/dev/null; then cat "$1" >&2; fail "$1 has: $2"; fi; }

cat > "$dir/bin/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
case "$*" in
  "simctl openurl"*)
    [ -z "${NO_PAGE:-}" ] || exit 0
    curl -fsS --max-time 10 "$4"
    curl -fsS --max-time 10 "${4}loaded"
    for second in 1 2 3 4 5; do curl -fsS --max-time 10 "${4}frames/$second/60"; done
    ;;
  "simctl terminate"*) ;;
  *)
    [ -z "${MUTE:-}" ] || { echo "no answer" >&2; exit 1; }
    case "$*" in
      "simctl list devices booted") echo "ci-26.2 (DEVICE-1) (Booted)" ;;
      "simctl io DEVICE-1 screenshot "*) echo picture > "$5" ;;
      "simctl spawn DEVICE-1 log show"*) echo "SpringBoard: a fault" ;;
    esac
    ;;
esac
STUB
chmod +x "$dir/bin/xcrun"

# run <expected exit> <device> [VAR=value...]
run() {
  local want="$1" udid="$2" status=0
  shift 2
  : > "$dir/calls"
  rm -rf "${dir:?}/work/test-results"
  (cd "$dir/work" && env CALLS="$dir/calls" PATH="$dir/bin:$PATH" IOS_SIMULATOR_UDID="$udid" \
    IOS_SIMULATOR_PAGE_PAUSE=0.1 ${@+"$@"} bash "$here/prove_safari_page.sh") > "$dir/out" 2>&1 || status=$?
  [ "$status" = "$want" ] || { cat "$dir/out" >&2; fail "exit $status, expected $want"; }
}

run 0 DEVICE-1
has "$dir/out" "ios-simulator: iphone-safari loaded and drew the page after"
has "$dir/calls" "simctl openurl DEVICE-1 http://localhost:"
has "$dir/calls" "simctl terminate DEVICE-1 com.apple.mobilesafari"
hasnt "$dir/calls" "screenshot"
ok "a page that loads passes, on the device the environment names, and Safari is closed"

run 1 DEVICE-1 NO_PAGE=1 IOS_SIMULATOR_PAGE_LIMIT=0.5
has "$dir/out" "::error::ios-simulator: iphone-safari did not show a page of this machine in"
has "$dir/out" "ci-26.2 (DEVICE-1) (Booted)"
has "$dir/out" "SpringBoard: a fault"
has "$dir/out" "ios-simulator: the screen is in test-results/ios-simulator-page.png"
[ -s "$dir/work/test-results/ios-simulator-page.png" ] || fail "no screenshot in test-results/"
hasnt "$dir/out" "artifact"
run 1 DEVICE-1 NO_PAGE=1 IOS_SIMULATOR_PAGE_LIMIT=0.5 ROW_SCREENS_ARTIFACT=phone-screens-a-row
has "$dir/out" "kept as the artifact phone-screens-a-row of this run"
ok "a page that does not load fails at the limit with the devices, the screen and the system log"

run 1 DEVICE-1 NO_PAGE=1 MUTE=1 IOS_SIMULATOR_PAGE_LIMIT=0.5
has "$dir/out" "::error::ios-simulator: iphone-safari did not show a page of this machine in"
has "$dir/out" "ios-simulator: the screen could not be saved"
has "$dir/calls" "log show"
ok "a simulator that answers nothing is asked for every part, and the page's error stands"

run 1 ""
has "$dir/out" "::error::ios-simulator: IOS_SIMULATOR_UDID names no device to open a page in"
[ ! -s "$dir/calls" ] || fail "xcrun was called with no device: $(cat "$dir/calls")"
ok "no device is refused before any call"

echo "prove_safari_page_test: all cases pass"
