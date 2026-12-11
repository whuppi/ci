#!/usr/bin/env bash
# Tests: tool/phone_browser.sh
#
# Covers: the address among the test program's arguments, or inside the test program's
# redirect.html, reaches the simulator's open command, on the booted device or the one PHONE_DEVICE names; the
# script then waits; a failed open command fails the script with its code;
# no --phone, an unknown phone and no address are usage errors.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/xcrun" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
exit "${STUB_EXIT:-0}"
STUB
chmod +x "$dir/xcrun"

# run <expected exit> [VAR=value...] -- <arguments>: output in $dir/out and $dir/err.
run() {
  local want="$1"; shift
  local vars=()
  while [ "$1" != -- ]; do vars+=("$1"); shift; done
  shift
  : > "$dir/calls"
  local status=0
  env CALLS="$dir/calls" PHONE_XCRUN="$dir/xcrun" PHONE_WAIT="echo waited" ${vars[@]+"${vars[@]}"} \
    bash "$here/phone_browser.sh" "$@" > "$dir/out" 2> "$dir/err" || status=$?
  [ "$status" = "$want" ] || fail "exit $status, expected $want, for: $* ($(cat "$dir/err"))"
}

url="http://localhost:53124/abc/packages/test/src/runner/browser/static/index.html?managerUrl=ws%3A%2F%2Flocalhost%3A53124%2Fabc"

run 0 -- --user-data-dir=/tmp/x --phone=iphone-safari "$url" --disable-extensions
[ "$(cat "$dir/calls")" = "simctl openurl booted $url" ] || fail "the open command was: $(cat "$dir/calls")"
grep -F "waited" "$dir/out" > /dev/null || fail "the script did not wait after opening"
ok "the test program's address opens in the booted simulator, then the script waits"

run 0 PHONE_DEVICE=ABCD-1234 -- --phone=iphone-safari "$url"
[ "$(cat "$dir/calls")" = "simctl openurl ABCD-1234 $url" ] || fail "PHONE_DEVICE did not name the device: $(cat "$dir/calls")"
ok "PHONE_DEVICE names the simulator"

mkdir -p "$dir/profile"
printf '<script>location = "%s"</script>' "$url" > "$dir/profile/redirect.html"
run 0 -- --user-data-dir="$dir/profile" "$dir/profile/redirect.html" --phone=iphone-safari
[ "$(cat "$dir/calls")" = "simctl openurl booted $url" ] || fail "the address of the test program's own page was not read: $(cat "$dir/calls")"
ok "the address is read out of the test program's redirect.html"

run 7 STUB_EXIT=7 -- --phone=iphone-safari "$url"
! grep -F "waited" "$dir/out" > /dev/null || fail "the script waited after a failed open"
ok "a failed open command fails the script with its code"

run 2 -- "$url"
grep -F "no --phone=<phone>" "$dir/err" > /dev/null || fail "no --phone: $(cat "$dir/err")"
run 2 -- --phone=fridge "$url"
grep -F "no phone named fridge" "$dir/err" > /dev/null || fail "unknown phone: $(cat "$dir/err")"
[ ! -s "$dir/calls" ] || fail "an unknown phone ran a command"
run 2 -- --phone=iphone-safari --headless
grep -F "passed no address" "$dir/err" > /dev/null || fail "no address: $(cat "$dir/err")"
ok "no --phone, an unknown phone and no address are usage errors"

echo "phone_browser_test: all cases pass"
