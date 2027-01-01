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
  "iptables -N "*) [ -z "${CHAIN_THERE:-}" ] || exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\necho "ci-guest:x:997:"\n' > "$dir/bin/getent"
chmod +x "$dir/bin/sudo" "$dir/bin/getent"

close() { : > "$dir/calls"; PATH="$dir/bin:$PATH" CALLS="$dir/calls" bash "$here/close_host.sh" "$@"; }

[ "$(close)" = 997 ] || fail "the group's id was not printed"
want='groupadd --system --force ci-guest
iptables -N CI_GUEST
iptables -A CI_GUEST -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
iptables -A CI_GUEST -p udp --dport 53 -m addrtype --dst-type LOCAL -j RETURN
iptables -A CI_GUEST -p udp -d 168.63.129.16 --dport 53 -j RETURN
iptables -A CI_GUEST -p tcp --dport 53 -m addrtype --dst-type LOCAL -j RETURN
iptables -A CI_GUEST -p tcp -d 168.63.129.16 --dport 53 -j RETURN
iptables -A CI_GUEST -m addrtype --dst-type LOCAL -j REJECT
iptables -A CI_GUEST -d 169.254.0.0/16 -j REJECT
iptables -A CI_GUEST -d 168.63.129.16 -j REJECT
iptables -C OUTPUT -m owner --gid-owner 997 -j CI_GUEST
iptables -I OUTPUT -m owner --gid-owner 997 -j CI_GUEST'
[ "$(cat "$dir/calls")" = "$want" ] || { cat "$dir/calls" >&2; fail "the rules differ"; }
ok "the group's new connections to the host and to link-local are refused, replies and name resolution pass"

close 5555 > /dev/null
grep -Fx 'iptables -A CI_GUEST -p tcp -d 127.0.0.1 --dport 5555 -j RETURN' "$dir/calls" > /dev/null || fail "the phone's port is not open"
[ "$(grep -n 'dport 5555' "$dir/calls" | cut -d: -f1)" -lt "$(grep -n 'dst-type LOCAL -j REJECT' "$dir/calls" | cut -d: -f1)" ] ||
  fail "the port is opened after the refusal"
ok "a named port is open, before the refusal"

CHAIN_THERE=1 PATH="$dir/bin:$PATH" CALLS="$dir/calls2" bash "$here/close_host.sh" > /dev/null
grep -Fx 'iptables -F CI_GUEST' "$dir/calls2" > /dev/null || fail "a chain that is there was not flushed"
ok "a second run leaves the same rules"

code=0
close '5555; rm' > /dev/null 2>&1 || code=$?
[ "$code" = 2 ] || fail "a word that is no port was taken"
ok "a word that is no port is refused"
echo "close_host_test: all cases pass"
