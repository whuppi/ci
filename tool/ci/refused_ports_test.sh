#!/usr/bin/env bash
# Proves refused_ports.sh offline, on a sudo that prints a kernel log: the refusals
# are counted by address and port, most first; other lines and no refusal print
# nothing; a log that cannot be read is said. Each passes.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir="$(mktemp -d)"
trap 'rm -rf "${dir:?}"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
printf '#!/usr/bin/env bash\n[ -z "${NO_LOG:-}" ] || exit 1\ncat "$LOG"\n' > "$dir/bin/sudo"
chmod +x "$dir/bin/sudo"
line() { echo "[  1.0] ci-refused: IN= OUT=lo SRC=127.0.0.1 DST=$1 LEN=60 PROTO=$2 SPT=4444 DPT=$3 WINDOW=1"; }
{ line 127.0.0.1 TCP 5554; line 127.0.0.1 TCP 40000; line 127.0.0.1 TCP 40000; line 169.254.169.254 TCP 80; echo "[  2.0] usb: DPT=7"; } > "$dir/log"

run() { env PATH="$dir/bin:$PATH" LOG="$dir/log" "$@" bash "$here/refused_ports.sh" macos-vm; }

out="$(run)"
want='macos-vm: refused to the machine'"'"'s user (count, address:port, protocol):
macos-vm:   2 127.0.0.1:40000 TCP'
[ "$(sed -n 1,2p <<< "$out")" = "$want" ] || fail "the count: $out"
grep -F "1 127.0.0.1:5554 TCP" <<< "$out" > /dev/null || fail "a port is missing: $out"
[ "$(grep -c . <<< "$out")" = 4 ] || fail "another line was counted: $out"
ok "refusals are counted by address and port, most first"
for port in $(seq 6001 6043); do line 127.0.0.1 TCP "$port"; done > "$dir/log"
out="$(run)"
[ "$(grep -c '127.0.0.1:' <<< "$out")" = 40 ] || fail "not forty addresses: $out"
grep -F "and 3 more addresses" <<< "$out" > /dev/null || fail "the ones left out are not said: $out"
ok "past forty addresses the rest is counted, never dropped silently"
echo "[  2.0] usb: DPT=7" > "$dir/log"
[ -z "$(run)" ] || fail "no refusal printed a line"
ok "nothing refused prints nothing"
[ "$(run NO_LOG=1)" = "macos-vm: the kernel's log cannot be read, so what was refused is unknown" ] || fail "an unreadable log is not said"
ok "a log that cannot be read is said, and passes"
echo "refused_ports_test: all cases pass"
