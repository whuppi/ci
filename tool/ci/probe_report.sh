#!/usr/bin/env bash
# Probe only: the firewall's counters, the refused addresses, and the users of the
# phone's processes and listening ports.
set -uo pipefail

sudo iptables -L CI_GUEST -v -n || true
bash "$(dirname "$0")/refused_ports.sh" probe
ps -eo user:12,pid,args | grep -E '[q]emu-system|[a]db' | cut -c1-140 || true
sudo ss -ltnpe 2> /dev/null | cut -c1-160 || true
