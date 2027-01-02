#!/usr/bin/env bash
# Proves check_phone_walls.sh offline, on an adb whose phone opens the addresses a
# case names: it waits for the control, is red with no network, red when any wall
# opens and names it, green when none does.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/sdk/platform-tools"
cat > "$dir/sdk/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
# adb -s <serial> shell "toybox nc -w 5 <host> <port> ...": 0 when "$OPEN" holds it.
words="$4"
case "$words" in
  *"toybox nc"*)
    read -r _ _ _ _ host port _ <<< "$words"
    if [ "$host:$port" = 1.1.1.1:443 ] && [ -n "${LATE:-}" ]; then
      n=$(cat "$COUNT" 2>/dev/null || echo 0); echo $((n + 1)) > "$COUNT"
      [ "$n" -ge 1 ] || { echo 1; exit 0; }
    fi
    case " ${OPEN:-} " in *" $host:$port "*) echo 0 ;; *) echo 1 ;; esac ;;
  *) echo ;;
esac
STUB
chmod +x "$dir/sdk/platform-tools/adb"

# run <status> VAR=value...
run() {
  local want="$1" code=0
  shift
  rm -f "$dir/count"
  env ANDROID_HOME="$dir/sdk" ANDROID_SERIAL=emulator-5554 COUNT="$dir/count" ANDROID_EMULATOR_NETWORK_LIMIT=6 "$@" \
    bash "$here/check_phone_walls.sh" > "$dir/out" 2>&1 || code=$?
  [ "$code" = "$want" ] || fail "exit $code, expected $want: $(cat "$dir/out")"
}

base="1.1.1.1:443 10.0.2.2:5038"
run 0 OPEN="$base"
grep -F "nothing of the runner" "$dir/out" > /dev/null || fail "no verdict"
ok "a phone that opens the control and no wall passes"
run 0 OPEN="$base" LATE=1
ok "a network that comes up late is waited for"
run 1 OPEN=
grep -F "opened no address outside" "$dir/out" > /dev/null || fail "no network is not said"
ok "a phone with no network is red: closed proves nothing"
run 1 OPEN="$base 10.0.2.2:22 169.254.169.254:80"
grep -F "the phone's shell opens 10.0.2.2:22 169.254.169.254:80" "$dir/out" > /dev/null || fail "the open walls are not named: $(cat "$dir/out")"
ok "an open wall is red and named"
run 1 OPEN=1.1.1.1:443
grep -F "does not open its own adb server" "$dir/out" > /dev/null || fail "the loopback control is not said"
ok "a phone that cannot reach the runner at all is red"
echo "check_phone_walls_test: all cases pass"
