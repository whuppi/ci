#!/usr/bin/env bash
# Proves adb_start.sh offline with a stub adb in a fake SDK: the server starts,
# then the devices are listed, and a server that fails to start ends the script
# before the listing; a call that never ends is ended at its limit. Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir -p "$dir/sdk/platform-tools"

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

cat > "$dir/sdk/platform-tools/adb" <<'STUB'
#!/usr/bin/env bash
echo "adb $*" >> "$LOG"
[ "$1" != "${HANG:-}" ] || sleep 30
[ "$1" != start-server ] || [ -z "${START_FAIL:-}" ] || exit 4
STUB
chmod +x "$dir/sdk/platform-tools/adb"

: > "$dir/log"
env ANDROID_HOME="$dir/sdk" LOG="$dir/log" bash "$here/adb_start.sh"
printf 'adb start-server\nadb devices\n' > "$dir/want"
cmp -s "$dir/log" "$dir/want" || { cat "$dir/log" >&2; fail "the adb calls differ"; }
ok "start-server, then devices"

: > "$dir/log"
got=0
env ANDROID_HOME="$dir/sdk" LOG="$dir/log" START_FAIL=1 bash "$here/adb_start.sh" || got=$?
[ "$got" = 4 ] || fail "exit $got, expected 4"
[ "$(cat "$dir/log")" = "adb start-server" ] || fail "devices was listed after a failed start"
ok "a server that fails to start ends the script with its status, before the listing"

for call in start-server devices; do
  SECONDS=0
  got=0
  env ANDROID_HOME="$dir/sdk" LOG="$dir/log" HANG="$call" ANDROID_EMULATOR_ADB_LIMIT=0.5 bash "$here/adb_start.sh" 2> "$dir/err" || got=$?
  [ "$got" = 124 ] || fail "$call never ended: exit $got, expected 124"
  [ "$SECONDS" -lt 15 ] || fail "$call was not ended at its limit ($SECONDS s)"
  grep -F "$call' did not end in 0.5 seconds" "$dir/err" > /dev/null || fail "$call is not named: $(cat "$dir/err")"
done
ok "a call that never ends is ended at ANDROID_EMULATOR_ADB_LIMIT and named"

echo "adb_start_test: all cases pass"
