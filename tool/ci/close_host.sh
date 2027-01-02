#!/usr/bin/env bash
# Makes the user a virtual machine runs as, and closes its way to the host. qemu
# runs the package's code's machine, so it runs as a user of its own that holds
# nothing: no sudo, no right to read another user's process, and only the files
# tool/ci/grant_access.sh names. QEMU's user network reaches the host's loopback
# and the link-local range (the cloud's metadata address) on behalf of the guest,
# so this gives that user a firewall rule: a new connection to an address of the
# host, to 169.254.0.0/16 or to 168.63.129.16 (Azure's platform address, which serves
# a hosted runner's machine and is not link-local) is refused, but for name resolution
# on the host and at that address, and the tcp ports named, such as the adb port of a
# phone on the host. Replies to the host's own connections (ssh into the guest) pass.
#
# Prints the user's and the group's id as <uid>:<gid>, which the caller starts the
# machine under:
#   sudo setpriv --reuid=<uid> --regid=<gid> --init-groups -- <qemu…>
# Linux only, with sudo. A second run leaves the same user and rules.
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
getent passwd "$group" > /dev/null ||
  sudo useradd --system --gid "$group" --no-create-home --shell /usr/sbin/nologin "$group"
uid="$(getent passwd "$group" | cut -d: -f3)"
[ -n "$uid" ] || { echo "::error::close_host: the user $group has no id" >&2; exit 1; }
# The accelerator's device belongs to this group, where the system has one.
if getent group kvm > /dev/null; then sudo usermod -a -G kvm "$group"; fi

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
# refuse <match words…>: refused, and logged first, so tool/ci/refused_ports.sh can name
# what was tried.
refuse() {
  rule "$@" -m limit --limit 20/second -j LOG --log-prefix "ci-refused: "
  rule "$@" -j REJECT
}
refuse -m addrtype --dst-type LOCAL
refuse -d 169.254.0.0/16
refuse -d 168.63.129.16
sudo iptables -C OUTPUT -m owner --uid-owner "$uid" -j "$chain" 2> /dev/null ||
  sudo iptables -I OUTPUT -m owner --uid-owner "$uid" -j "$chain"
printf '%s:%s\n' "$uid" "$gid"
