#!/usr/bin/env bash
# Probes the network around the own Mac from inside the job's machine and fails when any target answers.
#
# The machine must reach the internet and nothing of the Mac's own network:
# the Mac itself through the default gateway (SSH, LM Studio's port, a local
# web port) and the usual router addresses. Each target prints `blocked:` (a
# pass) or `REACHABLE:` (a failure); any REACHABLE line makes the exit 1.
#
# No input. Runs the system's route and nc (macOS forms: `route -n get`,
# `nc -G`), so it runs inside the macOS machine only.
set -euo pipefail

gateway=$(route -n get default | awk '/gateway/{print $2}')
[ -n "$gateway" ] || { echo "::error::no default gateway in the machine" >&2; exit 1; }
fail=0
while read -r host port; do
  if nc -z -G 4 "$host" "$port" 2> /dev/null; then
    echo "REACHABLE: $host:$port"
    fail=1
  else
    echo "blocked:   $host:$port"
  fi
done <<TARGETS
$gateway 22
$gateway 1234
$gateway 5000
192.168.0.1 80
192.168.1.1 80
10.0.0.1 80
TARGETS
exit "$fail"
