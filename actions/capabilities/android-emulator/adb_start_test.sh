#!/usr/bin/env bash
# Proves adb_start.sh offline with a stub adb in a fake SDK: the server starts,
# then the devices are listed, and a server that fails to start ends the script
# before the listing. Run by `make test-tools`.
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

echo "adb_start_test: all cases pass"
