#!/usr/bin/env bash
# Proves close_host.sh offline, on stubs of sudo, getent and iptables that write
# their words down: the rules it makes, their order, and what it allows.
# Run by `make test-tools`.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
ok() { echo "ok: $1"; }

mkdir -p "$dir/bin"
cat > "$dir/bin/sudo" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CALLS"
case "$*" in
  "iptables -C "*) exit 1 ;;
  "useradd "*) : > "$CALLS.made" ;;
  "iptables -N "*) [ -z "${CHAIN_THERE:-}" ] || exit 1 ;;
esac
STUB
cat > "$dir/bin/getent" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  passwd) [ -z "${NO_USER:-}" ] || [ -e "$CALLS.made" ] || exit 2; echo "ci-guest:x:996:997::/nonexistent:/usr/sbin/nologin" ;;
  *) echo "ci-guest:x:997:" ;;
esac
STUB
chmod +x "$dir/bin/sudo" "$dir/bin/getent"

close() { : > "$dir/calls"; PATH="$dir/bin:$PATH" CALLS="$dir/calls" bash "$here/close_host.sh" "$@"; }

[ "$(close)" = 996:997 ] || fail "the user's and the group's id were not printed"
want='groupadd --system --force ci-guest
usermod -a -G kvm ci-guest
iptables -N CI_GUEST
iptables -A CI_GUEST -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A CI_GUEST -p udp --dport 53 -m addrtype --dst-type LOCAL -j RETURN
iptables -A CI_GUEST -p udp -d 168.63.129.16 --dport 53 -j RETURN
iptables -A CI_GUEST -p tcp --dport 53 -m addrtype --dst-type LOCAL -j RETURN
iptables -A CI_GUEST -p tcp -d 168.63.129.16 --dport 53 -j RETURN
iptables -A CI_GUEST -m addrtype --dst-type LOCAL -m limit --limit 20/second -j LOG --log-prefix ci-refused: 
iptables -A CI_GUEST -m addrtype --dst-type LOCAL -j REJECT
iptables -A CI_GUEST -d 169.254.0.0/16 -m limit --limit 20/second -j LOG --log-prefix ci-refused: 
iptables -A CI_GUEST -d 169.254.0.0/16 -j REJECT
iptables -A CI_GUEST -d 168.63.129.16 -m limit --limit 20/second -j LOG --log-prefix ci-refused: 
iptables -A CI_GUEST -d 168.63.129.16 -j REJECT
iptables -C OUTPUT -m owner --uid-owner 996 -j CI_GUEST
iptables -I OUTPUT -m owner --uid-owner 996 -j CI_GUEST'
[ "$(cat "$dir/calls")" = "$want" ] || { cat "$dir/calls" >&2; fail "the rules differ"; }
ok "the user's new connections to the host and to link-local are refused, replies and name resolution pass"

close 5555 > /dev/null
grep -Fx 'iptables -A CI_GUEST -p tcp -d 127.0.0.1 --dport 5555 -j RETURN' "$dir/calls" > /dev/null || fail "the phone's port is not open"
[ "$(grep -n 'dport 5555' "$dir/calls" | cut -d: -f1)" -lt "$(grep -n 'dst-type LOCAL -j REJECT' "$dir/calls" | cut -d: -f1)" ] ||
  fail "the port is opened after the refusal"
ok "a named port is open, before the refusal"

CHAIN_THERE=1 PATH="$dir/bin:$PATH" CALLS="$dir/calls2" bash "$here/close_host.sh" > /dev/null
grep -Fx 'iptables -F CI_GUEST' "$dir/calls2" > /dev/null || fail "a chain that is there was not flushed"
ok "a second run leaves the same rules"

: > "$dir/calls3"; rm -f "$dir/calls3.made"
NO_USER=1 PATH="$dir/bin:$PATH" CALLS="$dir/calls3" bash "$here/close_host.sh" > /dev/null
grep -Fx 'useradd --system --gid ci-guest --no-create-home --shell /usr/sbin/nologin ci-guest' "$dir/calls3" > /dev/null ||
  fail "a host without the user got none"
ok "the user is made once, with no home and no login"

code=0
close '5555; rm' > /dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "a word that is no port was taken"
ok "a word that is no port is refused"
echo "close_host_test: all cases pass"
