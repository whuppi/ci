#!/usr/bin/env bash
# Closes a virtual machine's way to its host. QEMU's user network reaches the host's
# loopback and the link-local range (the cloud's metadata address) on behalf of the
# guest, which runs the package's code. The machine runs under a group of its own,
# and this gives that group a firewall rule: a new connection to an address of the
# host, to 169.254.0.0/16 or to 168.63.129.16 (Azure's platform address, which serves
# a hosted runner's machine and is not link-local) is refused, but for name resolution
# on the host and at that address, and the tcp ports named, such as the adb port of a phone on the host. Replies to the host's
# own connections (ssh into the guest) pass.
#
# Prints the group's id, which the caller starts the machine under:
#   sudo setpriv --reuid="$(id -u)" --regid=<id> --init-groups -- <qemu…>
# Linux only, with sudo. A second run leaves the same rules.
#
# Usage: close_host.sh [<tcp port>...]
set -euo pipefail

group=ci-guest
chain=CI_GUEST
for port in "$@"; do
  case "$port" in
    '' | *[!0-9]*) echo "::error::close_host: '$port' is no port" >&2; exit 2 ;;
  esac
done

sudo groupadd --system --force "$group"
gid="$(getent group "$group" | cut -d: -f3)"
[ -n "$gid" ] || { echo "::error::close_host: the group $group has no id" >&2; exit 1; }

sudo iptables -N "$chain" 2> /dev/null || sudo iptables -F "$chain"
rule() { sudo iptables -A "$chain" "$@"; }
rule -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
for protocol in udp tcp; do
  rule -p "$protocol" --dport 53 -m addrtype --dst-type LOCAL -j RETURN
  rule -p "$protocol" -d 168.63.129.16 --dport 53 -j RETURN
done
for port in "$@"; do
  rule -p tcp -d 127.0.0.1 --dport "$port" -j RETURN
done
rule -m addrtype --dst-type LOCAL -j REJECT
rule -d 169.254.0.0/16 -j REJECT
rule -d 168.63.129.16 -j REJECT
sudo iptables -C OUTPUT -m owner --gid-owner "$gid" -j "$chain" 2> /dev/null ||
  sudo iptables -I OUTPUT -m owner --gid-owner "$gid" -j "$chain"
printf '%s\n' "$gid"
