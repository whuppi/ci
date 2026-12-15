#!/usr/bin/env bash
# connect.sh <owner/repo> <run-id> <host-key-line|-> [command…] — log in to a runner that
# actions/debug-ssh opened. The host-key line is the one the job's log prints, as
# [bore.pub]:<port> ssh-ed25519 <key>; give it as the third argument, or give - to paste it
# on standard input. It is the trust anchor: the job's log reaches you over GitHub's HTTPS,
# and the connection verifies the runner against that line alone, never against the
# network or the run's artifact. The artifact supplies only the login, and it must name the
# same port as the line.
#
# Waits for the ssh-info-<OS> artifact (it exists while the job is still running), then runs
# ssh. Exits non-zero, saying why, when the run ends without a tunnel or the port differs.
#
# The key is whichever key in your agent or ~/.ssh GitHub knows; set
# DEBUG_SSH_KEY=<path> to pick one when you hold several.
set -euo pipefail
usage="usage: connect.sh <owner/repo> <run-id> <host-key-line|-> [command…]"
repo="${1:?$usage}"
run="${2:?$usage}"
line="${3:?$usage}"
shift 3
if [ "$line" = - ]; then IFS= read -r line || true; fi
if [[ ! "$line" =~ ^\[bore\.pub\]:([0-9]+)\ ssh-ed25519\ [A-Za-z0-9+/=]+$ ]]; then
  echo "the host key line must be the job's line: [bore.pub]:<port> ssh-ed25519 <key>, as the job prints it" >&2
  exit 2
fi
line_port="${BASH_REMATCH[1]}"

dir="$(mktemp -d)"; trap 'rm -rf "${dir:?}"' EXIT
for _ in $(seq 1 120); do
  if gh run download "$run" -R "$repo" -p 'ssh-info-*' -D "$dir" >/dev/null 2>&1; then break; fi
  if [ "$(gh run view "$run" -R "$repo" --json status -q .status)" = completed ]; then
    echo "run $run ended without opening a tunnel; read its log: gh run view $run -R $repo --log-failed" >&2
    exit 1
  fi
  sleep 15
done
cmd="$(cat "$(find "$dir" -name connect.txt | sed -n 1p)")" \
  || { echo "no tunnel after 30 minutes of waiting on run $run" >&2; exit 1; }
port="$(printf '%s' "$cmd" | sed -nE 's/.*-p ([0-9]+).*/\1/p')"
user="$(printf '%s' "$cmd" | sed -nE 's/.* ([a-z]+)@bore\.pub.*/\1/p')"
if [ "$port" != "$line_port" ]; then
  echo "the run's tunnel is on port $port, not $line_port: the host key line is from another tunnel" >&2
  exit 1
fi

known="$dir/known_hosts"
(umask 077 && printf '%s\n' "$line" > "$known")
chmod 600 "$known"
key=()
[ -n "${DEBUG_SSH_KEY:-}" ] && key=(-i "$DEBUG_SSH_KEY" -o IdentitiesOnly=yes)
rc=0
ssh ${key[@]+"${key[@]}"} -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$known" \
  -o GlobalKnownHostsFile=/dev/null -o ServerAliveInterval=30 -o ConnectTimeout=20 \
  -p "$port" "$user@bore.pub" "$@" || rc=$?
exit "$rc"
