#!/usr/bin/env bash
# Tests: tool/ci/probe_mac_network.sh
# Runs the probe offline with route and nc stubbed: every target blocked
# passes, one reachable target fails and is named, and no gateway fails.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
probe="$here/probe_mac_network.sh"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok: $*"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/route" <<'STUB'
#!/usr/bin/env bash
[ -n "${STUB_GATEWAY:-}" ] && printf '    gateway: %s\n' "$STUB_GATEWAY"
exit 0
STUB
cat > "$dir/bin/nc" <<'STUB'
#!/usr/bin/env bash
target="$4:$5"
echo "$target" >> "$STUB_LOG"
[ "$target" = "${STUB_OPEN:-none}" ]
STUB
chmod +x "$dir/bin/route" "$dir/bin/nc"

run() { # run <gateway> <open target>
  : > "$dir/log"
  status=0
  PATH="$dir/bin:$PATH" STUB_GATEWAY="$1" STUB_OPEN="$2" STUB_LOG="$dir/log" bash "$probe" > "$dir/out" 2> "$dir/err" || status=$?
}

run 10.1.2.1 none
[ "$status" = 0 ] || fail "all blocked exited $status"
[ "$(grep -c '^blocked:' "$dir/out")" = 6 ] || fail "not six blocked lines: $(cat "$dir/out")"
grep -Fx "10.1.2.1:22" "$dir/log" > /dev/null || fail "the gateway's SSH port was not probed"
grep -Fx "10.0.0.1:80" "$dir/log" > /dev/null || fail "a router address was not probed"
ok "every target blocked passes, the gateway is probed on its ports"

run 10.1.2.1 10.1.2.1:1234
[ "$status" = 1 ] || fail "a reachable target exited $status"
grep -Fx "REACHABLE: 10.1.2.1:1234" "$dir/out" > /dev/null || fail "the reachable target is not named: $(cat "$dir/out")"
[ "$(wc -l < "$dir/log" | tr -d ' ')" = 6 ] || fail "a reachable target stopped the other probes"
ok "a reachable target fails, is named, and every other target is still probed"

run "" none
[ "$status" = 1 ] || fail "no gateway exited $status"
grep -F "no default gateway" "$dir/err" > /dev/null || fail "no gateway is not said"
ok "no default gateway fails"

echo "probe_mac_network_test: all cases pass"
